# frozen_string_literal: true

module DgLoading
  # 豁免点数计算（简化自 JT/T 617.1 / ADR 1.1.3.6 及 3.4、3.5 章）
  #
  # 普通包装：点数 = 净质量(kg) × 运输类别系数，整车合计不超过 1000 点。
  #   运输类别 1/2/3/4 的系数分别为 50/20/5/1，
  #   即单车净重上限分别为 20 / 50 / 200 / 1000 kg；
  #   运输类别 0 不适用豁免，车上只要有 TC0 普通包装货物，豁免即不成立。
  # 限量包装(LQ)：不进点数表，按整车 LQ 包件总毛重 8000 kg 另算（ADR 3.4）。
  # 例外数量(EQ)：不进点数表，按整车包件总数 1000 件另算（ADR 3.5）。
  #
  # 简化假设：质量统一按 kg 计（气体本应按 L、爆炸品按净爆炸物质量，见 README）。
  class ExemptionCalculator
    # 运输类别 -> 点数系数；nil 表示该类别不享受豁免
    COEFFICIENTS = {0 => nil, 1 => 50, 2 => 20, 3 => 5, 4 => 1}.freeze
    POINT_LIMIT = 1000
    LQ_GROSS_LIMIT_KG = 8_000
    EQ_PACKAGE_LIMIT = 1_000

    # @param items [Array<CargoItem>] 已解析（UN 已命中目录）的货物行
    # @return [ExemptionResult]
    def calculate(items)
      points = 0
      breakdown = []
      blockers = []
      lq_gross = 0.0
      eq_packages = 0

      items.each do |item|
        rec = item.record
        if item.regular?
          tc = rec.transport_category
          coeff = COEFFICIENTS.fetch(tc)
          if coeff.nil?
            blockers << {
              code: "TC0_NO_EXEMPTION",
              index: item.index,
              un: rec.un,
              message: "#{rec.un} #{rec.name} 属运输类别0，不适用小数量豁免"
            }
            breakdown << {index: item.index, un: rec.un, transport_category: tc,
                          quantity_kg: item.quantity_kg, coefficient: nil, points: nil}
          else
            contribution = (item.quantity_kg * coeff).round(2)
            points += contribution
            breakdown << {index: item.index, un: rec.un, transport_category: tc,
                          quantity_kg: item.quantity_kg, coefficient: coeff,
                          points: contribution}
          end
        elsif item.limited?
          lq_gross += item.quantity_kg
          breakdown << {index: item.index, un: rec.un, packing: "limited",
                        gross_mass_kg: item.quantity_kg, points: 0}
        else # excepted
          eq_packages += item.packages.to_i
          breakdown << {index: item.index, un: rec.un, packing: "excepted",
                        packages: item.packages.to_i, points: 0}
        end
      end

      points = points.round(2)

      if points > POINT_LIMIT
        blockers << {
          code: "POINTS_EXCEEDED",
          message: "豁免点数 #{points} 超过上限 #{POINT_LIMIT}（普通包装小数量豁免不成立）"
        }
      end
      if lq_gross > LQ_GROSS_LIMIT_KG
        blockers << {
          code: "LQ_GROSS_EXCEEDED",
          message: "限量包装总毛重 #{lq_gross.round(1)}kg 超过单车上限 #{LQ_GROSS_LIMIT_KG}kg"
        }
      end
      if eq_packages > EQ_PACKAGE_LIMIT
        blockers << {
          code: "EQ_PACKAGES_EXCEEDED",
          message: "例外数量包件总数 #{eq_packages} 超过单车上限 #{EQ_PACKAGE_LIMIT}件"
        }
      end

      ExemptionResult.new(
        eligible: blockers.empty?,
        points: points,
        point_limit: POINT_LIMIT,
        point_breakdown: breakdown,
        lq_gross_kg: lq_gross.round(2),
        lq_gross_limit: LQ_GROSS_LIMIT_KG,
        eq_packages: eq_packages,
        eq_package_limit: EQ_PACKAGE_LIMIT,
        blockers: blockers
      )
    end
  end
end
