# frozen_string_literal: true

module DgLoading
  # 装车配载校验编排器：
  # 解析录入 -> UN 目录查类别/项别/包装类别 -> 豁免点数 -> 隔离表逐对判定 -> 车辆/押运资质 -> 汇总报告
  class LoadingValidator
    # @param catalog [UnCatalog]
    # @param segregation [SegregationTable]
    def initialize(catalog: UnCatalog.load_default, segregation: SegregationTable.load_default)
      @catalog = catalog
      @segregation = segregation
      @exemption_calc = ExemptionCalculator.new
      @qual = QualificationChecker.new
    end

    # @param payload [Hash] 调度录入（cargoes/vehicle/escort，键名支持字符串或符号）
    # @return [LoadReport]
    def validate(payload)
      raise InputError, "输入必须是 Hash，收到 #{payload.class}" unless payload.is_a?(Hash)

      violations = []
      conditions = []
      relaxed_notices = []

      raw_items = Array(payload[:cargoes] || payload["cargoes"])
      if raw_items.empty?
        raise InputError, "cargoes 为空：没有可校验的货物"
      end

      items = []
      raw_items.each_with_index do |raw, i|
        idx = i + 1
        parsed = parse_item(raw, idx)
        if parsed.is_a?(Finding)
          violations << parsed
        else
          items << parsed
        end
      end

      resolved = items.select(&:record)
      records = resolved.map(&:record)

      # ---- 豁免点数（仅对 UN 已命中的行计算；UN 未命中行已在上面记账） ----
      exemption = @exemption_calc.calculate(resolved)
      if resolved.empty?
        # 没有任何一行能命中目录时，豁免无从谈起（fail-closed）
        exemption.eligible = false
        exemption.blockers << {
          code: "NO_RESOLVED_CARGO",
          message: "没有任何货物行命中危险货物目录，无法计算豁免点数，按不适用豁免处理"
        }
      end
      exempt = exemption.eligible
      exemption.blockers.each do |b|
        violations << Finding.new(
          code: b[:code], severity: "error",
          message: b[:message], refs: b.reject { |k| k == :code || k == :message }
        )
      end

      # ---- 隔离表逐对判定（i<j） ----
      segregation_findings = []
      resolved.combination(2).each do |a, b|
        result = @segregation.compare(a.record.seg_keys, b.record.seg_keys)
        segregation_findings << build_segregation_finding(a, b, result, exempt, violations, conditions, relaxed_notices)
      end

      # ---- 车辆 / 押运员资质 ----
      vehicle = build_vehicle(payload[:vehicle] || payload["vehicle"])
      escort = build_escort(payload[:escort] || payload["escort"])
      total_mass = resolved.sum(&:quantity_kg).to_f.round(2)

      vehicle_findings = vehicle.nil? ? [missing_vehicle_finding] :
                          @qual.check_vehicle(vehicle, records, exempt, total_mass)
      escort_findings = @qual.check_escort(escort, records, exempt)

      vehicle_findings.each { |f| route_finding(f, violations, conditions, relaxed_notices) }
      escort_findings.each { |f| route_finding(f, violations, conditions, relaxed_notices) }

      status = if violations.any?
                 "fail"
               elsif conditions.any? || relaxed_notices.any?
                 "pass_with_conditions"
               else
                 "pass"
               end

      LoadReport.new(
        status: status,
        violations: violations,
        conditions: conditions,
        relaxed_notices: relaxed_notices,
        segregation_findings: segregation_findings,
        exemption: exemption,
        summary: build_summary(status, items, exempt, violations, conditions, relaxed_notices)
      )
    end

    private

    def parse_item(raw, idx)
      unless raw.is_a?(Hash)
        return input_finding(idx, nil, "第 #{idx} 行货物必须是对象，收到 #{raw.class}")
      end

      un_input = (raw[:un] || raw["un"]).to_s
      if un_input.strip.empty?
        return input_finding(idx, nil, "第 #{idx} 行缺少 UN 编号")
      end

      record = @catalog.find(un_input)
      un_norm = @catalog.normalize_un(un_input)
      if record.nil?
        return Finding.new(
          code: "UN_NOT_FOUND", severity: "error",
          message: "#{un_norm} 不在危险货物目录中：禁止装车（fail-closed，不臆造类别）",
          refs: {index: idx, un_input: un_input}
        )
      end

      packing = (raw[:packing] || raw["packing"] || PACKING_REGULAR).to_s
      unless PACKINGS.include?(packing)
        return input_finding(idx, record.un, "packing 非法: #{packing.inspect}，允许值 #{PACKINGS.join('/')}")
      end

      qty = raw[:quantity_kg] || raw["quantity_kg"]
      packages = raw[:packages] || raw["packages"]
      begin
        qty_f = Float(qty)
      rescue ArgumentError, TypeError
        return input_finding(idx, record.un, "quantity_kg 必须是数字，收到 #{qty.inspect}")
      end
      if qty_f.negative?
        return input_finding(idx, record.un, "quantity_kg 不能为负数")
      end

      if packing == PACKING_LIMITED && record.lq.nil?
        return Finding.new(
          code: "LQ_NOT_PERMITTED", severity: "error",
          message: "#{record.un} #{record.name} 不允许按限量(LQ)运输（目录 lq 为空）",
          refs: {index: idx, un: record.un}
        )
      end
      if packing == PACKING_EXCEPTED
        if record.eq.nil?
          return Finding.new(
            code: "EQ_NOT_PERMITTED", severity: "error",
            message: "#{record.un} #{record.name} 不允许按例外数量(EQ)运输（目录 eq 为空）",
            refs: {index: idx, un: record.un}
          )
        end
        if packages.nil?
          return input_finding(idx, record.un, "例外数量包装必须提供 packages（包件数）")
        end
      end

      CargoItem.new(
        index: idx, un_input: un_norm, record: record,
        quantity_kg: qty_f, packing: packing,
        packages: packages.nil? ? nil : Integer(packages)
      )
    rescue ArgumentError => e
      input_finding(idx, un_norm, "第 #{idx} 行数据解析失败: #{e.message}")
    end

    def build_segregation_finding(a, b, result, exempt, violations, conditions, relaxed_notices)
      effective = result.rule
      relaxed = false
      message = nil

      if result.rule == "forbid"
        # 禁止同车在任何豁免下都不放宽
        violations << Finding.new(
          code: "SEGREGATION_FORBIDDEN", severity: "error",
          message: "#{a.record.un} 与 #{b.record.un} 禁止在同一运输单元运输（命中键 #{result.key_a}/#{result.key_b}，#{result.matched_by}）",
          refs: {index_a: a.index, index_b: b.index, key_a: result.key_a, key_b: result.key_b}
        )
      elsif result.separation_required? && exempt
        # 豁免成立：数字隔离要求放宽，但留痕
        relaxed = true
        effective = "allow"
        message = "小数量豁免成立，隔离要求【#{result.label}】放宽为可同车（禁止项不放宽，本项不属于禁止项）"
        relaxed_notices << Finding.new(
          code: "SEGREGATION_RELAXED", severity: "notice",
          message: "第#{a.index}行 #{a.record.un} 与第#{b.index}行 #{b.record.un}：#{message}",
          refs: {index_a: a.index, index_b: b.index, original_rule: result.rule}
        )
      elsif result.separation_required?
        conditions << Finding.new(
          code: "SEGREGATION_SEPARATION", severity: "warning",
          message: "第#{a.index}行 #{a.record.un} 与第#{b.index}行 #{b.record.un} 可同车，但须满足【#{result.label}】（命中键 #{result.key_a}/#{result.key_b}，#{result.matched_by}）",
          refs: {index_a: a.index, index_b: b.index, rule: result.rule,
                 key_a: result.key_a, key_b: result.key_b}
        )
      end

      SegregationFinding.new(
        index_a: a.index, index_b: b.index,
        un_a: a.record.un, un_b: b.record.un,
        rule: result.rule, label: result.label,
        matched_by: result.matched_by, key_a: result.key_a, key_b: result.key_b,
        relaxed: relaxed, effective_rule: effective,
        message: message
      )
    end

    def route_finding(finding, violations, conditions, relaxed_notices)
      case finding.severity
      when "error" then violations << finding
      when "warning" then conditions << finding
      else relaxed_notices << finding
      end
    end

    def input_finding(idx, un, message)
      Finding.new(code: "INPUT_INVALID", severity: "error",
                  message: message, refs: {index: idx, un: un}.reject { |_, v| v.nil? })
    end

    def missing_vehicle_finding
      Finding.new(code: "VEHICLE_MISSING", severity: "error",
                  message: "未提供车辆信息，无法核验车型批准与道路运输证类别许可", refs: {})
    end

    def build_vehicle(raw)
      return nil if raw.nil?

      Vehicle.new(
        plate: raw[:plate] || raw["plate"],
        approvals: Array(raw[:approvals] || raw["approvals"]),
        classes_allowed: Array(raw[:classes_allowed] || raw["classes_allowed"]).map(&:to_s),
        max_load_kg: raw[:max_load_kg] || raw["max_load_kg"]
      )
    end

    def build_escort(raw)
      return nil if raw.nil?

      Escort.new(
        name: raw[:name] || raw["name"],
        qual_classes: Array(raw[:qual_classes] || raw["qual_classes"]).map(&:to_s),
        specials: Array(raw[:specials] || raw["specials"]).map(&:to_s)
      )
    end

    def build_summary(status, items, exempt, violations, conditions, relaxed_notices)
      {
        cargo_lines: items.size,
        exemption_applies: exempt,
        violation_count: violations.size,
        condition_count: conditions.size,
        relaxed_notice_count: relaxed_notices.size,
        verdict: {
          "pass" => "校验通过，可按录入条件装车",
          "pass_with_conditions" => "校验通过但附带条件/放宽提示，须按提示落实分隔或资质安排",
          "fail" => "校验不通过，禁止装车"
        }.fetch(status)
      }
    end
  end
end
