# frozen_string_literal: true

require_relative "test_helper"

module DgLoading
  class QualificationCheckerTest < TestCase
    def setup
      @checker = QualificationChecker.new
    end

    def rec(un)
      catalog.find(un)
    end

    def test_required_approvals_for_flammable_liquid
      approvals = @checker.required_approvals([rec("UN1203")])
      assert_equal %w[FL], approvals
    end

    def test_required_approvals_for_oxidizer
      approvals = @checker.required_approvals([rec("UN1474")])
      assert_equal %w[OX], approvals
    end

    def test_required_approvals_for_explosives
      high = @checker.required_approvals([rec("UN0027")]) # 1.1D
      assert_equal %w[EXIII], high

      low = @checker.required_approvals([rec("UN0012")]) # 1.4S
      assert_equal %w[EXII], low

      both = @checker.required_approvals([rec("UN0027"), rec("UN0012")])
      assert_equal %w[EXIII EXII], both
    end

    def test_at_is_baseline_for_general_goods
      assert_equal %w[AT], @checker.required_approvals([rec("UN1789")])
    end

    def test_exiii_dominates_exii_requirement
      vehicle = full_vehicle(approvals: %w[EXIII AT])
      findings = @checker.check_vehicle(vehicle, [rec("UN0012")], false, 100)
      assert_empty findings.select { |f| f.code == "VEHICLE_APPROVAL_MISMATCH" }
    end

    def test_missing_approval_is_error_without_exemption
      vehicle = full_vehicle(approvals: %w[AT])
      findings = @checker.check_vehicle(vehicle, [rec("UN1203")], false, 100)
      assert_includes codes(findings), "VEHICLE_APPROVAL_MISMATCH"
    end

    def test_missing_approval_relaxes_to_notice_under_exemption
      vehicle = full_vehicle(approvals: %w[AT])
      findings = @checker.check_vehicle(vehicle, [rec("UN1203")], true, 100)
      assert_includes codes(findings), "VEHICLE_APPROVAL_RELAXED"
      refute_includes codes(findings), "VEHICLE_APPROVAL_MISMATCH"
    end

    def test_class_license_never_relaxes
      vehicle = full_vehicle(approvals: %w[FL AT], classes_allowed: %w[8])
      findings = @checker.check_vehicle(vehicle, [rec("UN1203")], true, 100)
      assert_includes codes(findings), "VEHICLE_CLASS_NOT_LICENSED"
    end

    def test_overload_detection
      vehicle = full_vehicle(max_load_kg: 500)
      findings = @checker.check_vehicle(vehicle, [rec("UN1203")], false, 600)
      assert_includes codes(findings), "VEHICLE_OVERLOAD"
    end

    def test_missing_escort_is_always_error
      findings = @checker.check_escort(nil, [rec("UN1203")], true)
      assert_equal %w[ESCORT_MISSING], codes(findings)
    end

    def test_escort_special_mismatch_error_then_relaxed
      escort = Escort.new(name: "甲", qual_classes: %w[1], specials: [])
      findings = @checker.check_escort(escort, [rec("UN0027")], false)
      assert_includes codes(findings), "ESCORT_SPECIAL_MISMATCH"

      relaxed = @checker.check_escort(escort, [rec("UN0027")], true)
      assert_includes codes(relaxed), "ESCORT_SPECIAL_RELAXED"
      refute_includes codes(relaxed), "ESCORT_SPECIAL_MISMATCH"
    end

    def test_escort_base_class_qualification_not_relaxed
      escort = Escort.new(name: "甲", qual_classes: %w[8], specials: [])
      findings = @checker.check_escort(escort, [rec("UN1203")], true)
      assert_includes codes(findings), "ESCORT_CLASS_MISMATCH"
    end
  end
end
