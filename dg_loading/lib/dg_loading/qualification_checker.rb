# frozen_string_literal: true

module DgLoading
  # 车辆与押运员资质匹配校验。
  #
  # 车型批准（简化自 ADR 9.1 / JT/T 617.2 第 7 章）：
  #   EXIII  1.1/1.2/1.3/1.5 项爆炸品（EXIII 可向下覆盖 EXII 的 1.4/1.6 项）
  #   EXII   1.4/1.6 项爆炸品
  #   FL     2.1 项易燃气体、第 3 类易燃液体
  #   OX     5.1 项氧化性物质、5.2 项有机过氧化物（简化：全部 5.x 要求 OX）
  #   AT     其余危险货物的通用车型
  #
  # 放宽策略（豁免成立时）：
  #   - 车型批准(EX/FL/OX)的专项要求放宽为提示；
  #   - 道路运输证的类别经营许可(classes_allowed)与押运员基础从业资格始终强制；
  #   - 押运员专项标注（爆炸品/剧毒/气体/感染性/放射性）放宽为提示，基础资格仍强制。
  class QualificationChecker
    HIGH_EXPLOSIVE_DIVISIONS = %w[1.1 1.2 1.3 1.5].freeze
    LOW_EXPLOSIVE_DIVISIONS = %w[1.4 1.6].freeze

    # 更高批准可覆盖更低要求的关系
    APPROVAL_DOMINANCE = {
      "EXII" => %w[EXII],
      "EXIII" => %w[EXIII EXII]
    }.freeze

    # @param records [Array<UnCatalog::Record>] 车上全部货物的目录记录
    # @return [Array<String>] 需要的车型批准代码
    def required_approvals(records)
      required = []
      divisions = records.flat_map(&:seg_keys).uniq
      klasses = records.map(&:klass).uniq

      if divisions.any? { |d| HIGH_EXPLOSIVE_DIVISIONS.include?(major_division(d)) }
        required << "EXIII"
      end
      if divisions.any? { |d| LOW_EXPLOSIVE_DIVISIONS.include?(major_division(d)) }
        required << "EXII"
      end
      if klasses.include?("3") || divisions.include?("2.1")
        required << "FL"
      end
      if klasses.include?("5")
        required << "OX"
      end
      required << "AT" if required.empty?
      required.uniq
    end

    # @return [Array<String>] 道路运输证需要覆盖的类别
    def required_classes(records)
      records.map(&:klass).uniq.sort
    end

    # @return [Array<String>] 押运员需要的专项标注
    def required_escort_specials(records)
      records.flat_map(&:escort_special).uniq.sort
    end

    # @param vehicle [Vehicle]
    # @param records [Array<UnCatalog::Record>]
    # @param exempt [Boolean] 小数量豁免是否成立
    # @param total_mass_kg [Float] 本车申报总质量（净重或毛重按录入口径）
    # @return [Array<Finding>] error=硬性不符；notice=豁免下放宽的提示
    def check_vehicle(vehicle, records, exempt, total_mass_kg)
      findings = []
      return findings if vehicle.nil?

      have = Array(vehicle.approvals).map(&:to_s).map(&:upcase)
      required_approvals(records).each do |need|
        next if approval_satisfied?(have, need)

        findings << if exempt
                      Finding.new(
                        code: "VEHICLE_APPROVAL_RELAXED", severity: "notice",
                        message: "车型批准 #{need} 在小数量豁免下放宽（车辆现有批准: #{list_or_none(have)}）",
                        refs: {required: need, actual: have}
                      )
                    else
                      Finding.new(
                        code: "VEHICLE_APPROVAL_MISMATCH", severity: "error",
                        message: "车辆 #{vehicle.plate} 缺少所需车型批准 #{need}（现有: #{list_or_none(have)}）",
                        refs: {required: need, actual: have}
                      )
                    end
      end

      allowed = Array(vehicle.classes_allowed).map(&:to_s)
      missing_classes = required_classes(records) - allowed
      unless missing_classes.empty?
        findings << Finding.new(
          code: "VEHICLE_CLASS_NOT_LICENSED", severity: "error",
          message: "道路运输证类别许可不含: #{missing_classes.join(', ')}（该经营许可不随小数量豁免放宽）",
          refs: {missing: missing_classes, licensed: allowed}
        )
      end

      unless vehicle.max_load_kg.nil?
        if total_mass_kg > vehicle.max_load_kg.to_f
          findings << Finding.new(
            code: "VEHICLE_OVERLOAD", severity: "error",
            message: "申报总质量 #{total_mass_kg.round(1)}kg 超过车辆核定载质量 #{vehicle.max_load_kg}kg",
            refs: {total_kg: total_mass_kg, max_load_kg: vehicle.max_load_kg.to_f}
          )
        end
      end

      findings
    end

    # @param escort [Escort] 为 nil 表示未派押运员
    # @param records [Array<UnCatalog::Record>]
    # @param exempt [Boolean]
    # @return [Array<Finding>]
    def check_escort(escort, records, exempt)
      findings = []

      if escort.nil?
        findings << Finding.new(
          code: "ESCORT_MISSING", severity: "error",
          message: "道路运输危险货物必须配备押运员（不随小数量豁免放宽）", refs: {}
        )
        return findings
      end

      have_classes = Array(escort.qual_classes).map(&:to_s)
      missing_classes = required_classes(records) - have_classes
      unless missing_classes.empty?
        findings << Finding.new(
          code: "ESCORT_CLASS_MISMATCH", severity: "error",
          message: "押运员 #{escort.name} 从业资格类别不含: #{missing_classes.join(', ')}",
          refs: {missing: missing_classes, actual: have_classes}
        )
      end

      have_specials = Array(escort.specials).map(&:to_s)
      required_escort_specials(records).each do |need|
        next if have_specials.include?(need)

        findings << if exempt
                      Finding.new(
                        code: "ESCORT_SPECIAL_RELAXED", severity: "notice",
                        message: "押运员专项标注 #{need} 在小数量豁免下放宽（现有标注: #{list_or_none(have_specials)}）",
                        refs: {required: need, actual: have_specials}
                      )
                    else
                      Finding.new(
                        code: "ESCORT_SPECIAL_MISMATCH", severity: "error",
                        message: "押运员 #{escort.name} 缺少专项资质标注 #{need}",
                        refs: {required: need, actual: have_specials}
                      )
                    end
      end

      findings
    end

    private

    def approval_satisfied?(have, need)
      return true if have.include?(need)

      # EXIII 可覆盖 EXII 要求
      have.any? { |h| Array(APPROVAL_DOMINANCE[h]).include?(need) }
    end

    def major_division(seg_key)
      seg_key.to_s.split("(").first
    end

    def list_or_none(arr)
      arr.empty? ? "无" : arr.join(", ")
    end
  end
end
