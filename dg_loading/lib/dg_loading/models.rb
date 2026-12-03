# frozen_string_literal: true

module DgLoading
  # 一行待运货物（调度员录入的一条 UN 编号条目）
  CargoItem = Struct.new(
    :index, :un_input, :record, :quantity_kg, :packing, :packages,
    keyword_init: true
  ) do
    def regular?
      packing == PACKING_REGULAR
    end

    def limited?
      packing == PACKING_LIMITED
    end

    def excepted?
      packing == PACKING_EXCEPTED
    end

    def un
      record&.un || un_input
    end
  end

  # 注意：Ruby 2.6 中 Struct.new 块内定义的常量不会挂到生成的子类名上，
  # 因此包装类型常量统一在模块层定义，业务代码用 DgLoading::PACKING_* / PACKINGS。
  PACKING_REGULAR = "regular"
  PACKING_LIMITED = "limited"
  PACKING_EXCEPTED = "excepted"
  PACKINGS = [PACKING_REGULAR, PACKING_LIMITED, PACKING_EXCEPTED].freeze

  # 车辆资质信息（来自道路运输证/罐体/车型批准）
  Vehicle = Struct.new(
    :plate, :approvals, :classes_allowed, :max_load_kg,
    keyword_init: true
  )

  # 押运员资质信息
  Escort = Struct.new(
    :name, :qual_classes, :specials,
    keyword_init: true
  )

  # 单条规则结论
  Finding = Struct.new(
    :code, :severity, :message, :refs,
    keyword_init: true
  ) do
    def to_h
      {code: code, severity: severity, message: message, refs: refs || {}}
    end
  end

  # 一对货物之间的隔离判定明细
  SegregationFinding = Struct.new(
    :index_a, :index_b, :un_a, :un_b, :rule, :label,
    :matched_by, :key_a, :key_b, :relaxed, :effective_rule, :message,
    keyword_init: true
  ) do
    def to_h
      members.each_with_object({}) { |m, h| h[m] = send(m) }
    end
  end

  # 豁免点数计算结果
  ExemptionResult = Struct.new(
    :eligible, :points, :point_limit, :point_breakdown,
    :lq_gross_kg, :lq_gross_limit, :eq_packages, :eq_package_limit,
    :blockers,
    keyword_init: true
  ) do
    def eligible?
      !!eligible
    end

    def to_h
      h = {}
      members.each { |m| h[m] = send(m) }
      h
    end
  end

  # 整车配载校验报告
  LoadReport = Struct.new(
    :status, :violations, :conditions, :relaxed_notices,
    :segregation_findings, :exemption, :summary,
    keyword_init: true
  ) do
    def pass?
      status == "pass"
    end

    def to_h
      {
        status: status,
        summary: summary,
        exemption: exemption&.to_h,
        violations: violations.map(&:to_h),
        conditions: conditions.map(&:to_h),
        relaxed_notices: relaxed_notices.map(&:to_h),
        segregation_findings: segregation_findings.map(&:to_h)
      }
    end
  end
end
