# frozen_string_literal: true

require_relative "test_helper"

module DgLoading
  class LoadingValidatorTest < TestCase
    # ---- 基本通过路径 ----

    def test_compatible_load_passes
      # 故意让豁免不成立：600*1(TC4) + 100*5(TC3) = 1100 点 > 1000，
      # 因此 4.1/5.1 的隔离1不会被放宽，而是作为配载条件输出
      report = validator.validate(payload([
        cargo("UN1944", 600), # 4.1 安全火柴
        cargo("UN1474", 100)  # 5.1 硝酸镁
      ]))
      assert_equal "fail", report.status # 点数超限本身是硬性违规
      refute report.exemption.eligible?
      assert_includes codes(report.conditions), "SEGREGATION_SEPARATION"
    end

    def test_compatible_load_with_separation_relaxed_when_exempt
      # 豁免成立时同一对货物的隔离1被放宽，只留放宽提示、无违规
      report = validator.validate(payload([
        cargo("UN1944", 100), # 100点
        cargo("UN1474", 40)   # 200点 => 合计300点
      ]))
      assert report.exemption.eligible?
      assert_empty report.violations
      assert_includes codes(report.relaxed_notices), "SEGREGATION_RELAXED"
      assert_empty report.conditions
    end

    def test_clean_load_passes_without_conditions
      report = validator.validate(payload([
        cargo("UN1066", 50), # 2.2 压缩氮
        cargo("UN1977", 50)  # 2.2 液氮，同项别
      ]))
      assert_equal "pass", report.status
      assert_empty report.violations
      assert_empty report.conditions
    end

    # ---- UN 目录 fail-closed ----

    def test_unknown_un_is_violation_not_guess
      report = validator.validate(payload([cargo("UN9999", 10)]))
      assert_equal "fail", report.status
      assert_includes codes(report.violations), "UN_NOT_FOUND"
      # 全部未命中时豁免不成立（fail-closed），不能显示"豁免成立"
      refute report.exemption.eligible?
      assert_includes codes(report.violations), "NO_RESOLVED_CARGO"
    end

    def test_invalid_input_shapes
      assert_raises(InputError) { validator.validate({}) }
      assert_raises(InputError) { validator.validate("not a hash") }
    end

    def test_bad_quantity_and_packing_reported
      report = validator.validate(payload([
        cargo("UN1203", "abc")
      ]))
      assert_includes codes(report.violations), "INPUT_INVALID"

      report2 = validator.validate(payload([
        {un: "UN1203", quantity_kg: 10, packing: "weird"}
      ]))
      assert_includes codes(report2.violations), "INPUT_INVALID"
    end

    def test_lq_not_permitted_for_catalog_entry
      # UN1394 碳化铝 lq 为 null
      report = validator.validate(payload([
        cargo("UN1394", 5, packing: "limited")
      ]))
      assert_includes codes(report.violations), "LQ_NOT_PERMITTED"
    end

    def test_eq_requires_package_count_and_permission
      missing = validator.validate(payload([cargo("UN1845", 1, packing: "excepted")]))
      assert_includes codes(missing.violations), "INPUT_INVALID"

      not_allowed = validator.validate(payload([
        cargo("UN1394", 1, packing: "excepted", packages: 10)
      ]))
      assert_includes codes(not_allowed.violations), "EQ_NOT_PERMITTED"
    end

    # ---- 隔离规则端到端 ----

    def test_forbidden_pair_fails_even_with_exemption
      # UN1361 4.2（50kg, TC3 => 250点）+ UN1474 5.1（40kg, TC3 => 200点）
      # 点数 450 < 1000 本可豁免，但 4.2/5.1 是 forbid，禁止项不放宽
      report = validator.validate(payload([
        cargo("UN1361", 50),
        cargo("UN1474", 40)
      ]))
      assert_equal "fail", report.status
      assert report.exemption.eligible?
      assert_includes codes(report.violations), "SEGREGATION_FORBIDDEN"
      pair = report.segregation_findings.first
      assert_equal "forbid", pair.rule
      refute pair.relaxed
    end

    def test_separation_relaxed_under_exemption_with_notice
      # 3类/8类 = separate_1；小数量下豁免成立 -> 放宽并留痕
      report = validator.validate(payload([
        cargo("UN1993", 100), # TC3 => 500点
        cargo("UN1789", 50)   # TC2 => 1000点 => 合计1500，超了，先减量
      ]))
      refute report.exemption.eligible?

      report = validator.validate(payload([
        cargo("UN1993", 50),  # 250点
        cargo("UN1789", 10)   # 200点 => 450点，豁免成立
      ]))
      assert report.exemption.eligible?
      pair = report.segregation_findings.first
      assert_equal "separate_1", pair.rule
      assert pair.relaxed
      assert_equal "allow", pair.effective_rule
      assert_includes codes(report.relaxed_notices), "SEGREGATION_RELAXED"
      assert_empty report.violations
    end

    def test_separation_becomes_condition_without_exemption
      # 3类/8类 separate_1；点数超限豁免不成立 -> 必须落实隔离1
      report = validator.validate(payload([
        cargo("UN1993", 190), # TC3 => 950点
        cargo("UN1789", 10)   # TC2 => 200点 => 1150点
      ]))
      refute report.exemption.eligible?
      assert_includes codes(report.violations), "POINTS_EXCEEDED"
      assert_includes codes(report.conditions), "SEGREGATION_SEPARATION"
      pair = report.segregation_findings.first
      refute pair.relaxed
      assert_equal "separate_1", pair.effective_rule
    end

    def test_subsidiary_risk_drives_cartesian_worst_rule
      # UN2014 [5.1,8] + UN1361 [4.2] -> 4.2/5.1 forbid
      report = validator.validate(payload([
        cargo("UN2014", 10),
        cargo("UN1361", 10)
      ]))
      assert_includes codes(report.violations), "SEGREGATION_FORBIDDEN"
    end

    # ---- 资质端到端 ----

    def test_vehicle_and_escort_mismatch_fail_the_load
      # 60kg TC2 => 1200 点，豁免不成立，车型批准要求保持硬性
      bad_vehicle = full_vehicle(approvals: %w[AT], classes_allowed: %w[8])
      report = validator.validate(payload([cargo("UN1203", 60)], vehicle: bad_vehicle))
      assert_includes codes(report.violations), "VEHICLE_APPROVAL_MISMATCH"
      assert_includes codes(report.violations), "VEHICLE_CLASS_NOT_LICENSED"
      assert_equal "fail", report.status
    end

    def test_missing_vehicle_and_escort_reported
      report = LoadingValidator.new.validate(cargoes: [cargo("UN1203", 10)])
      assert_includes codes(report.violations), "VEHICLE_MISSING"
      assert_includes codes(report.violations), "ESCORT_MISSING"
    end

    def test_limited_and_excepted_lines_run_through_end_to_end
      report = validator.validate(payload([
        cargo("UN1203", 1000, packing: "limited"),
        cargo("UN1845", 0, packing: "excepted", packages: 200)
      ]))
      assert_equal 1000, report.exemption.lq_gross_kg
      assert_equal 200, report.exemption.eq_packages
      assert report.exemption.eligible?
      assert_equal "pass", report.status
    end

    def test_report_is_json_serializable
      report = validator.validate(payload([cargo("UN1203", 10)]))
      json = JSON.generate(report.to_h)
      parsed = JSON.parse(json)
      assert_equal %w[status summary exemption violations conditions
                      relaxed_notices segregation_findings].sort, parsed.keys.sort
    end
  end
end
