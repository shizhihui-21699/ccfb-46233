# frozen_string_literal: true

require_relative "test_helper"

module DgLoading
  class ExemptionCalculatorTest < TestCase
    def item(un, qty, packing: "regular", packages: nil)
      rec = catalog.find(un)
      refute_nil rec, "测试数据准备失败: #{un}"
      CargoItem.new(index: 1, un_input: rec.un, record: rec,
                    quantity_kg: qty.to_f, packing: packing, packages: packages)
    end

    def test_tc2_coefficient_is_20
      result = ExemptionCalculator.new.calculate([item("UN1203", 10)]) # TC2
      assert_equal 200, result.points
      assert result.eligible?
      assert_equal 20, result.point_breakdown.first[:coefficient]
    end

    def test_tc1_boundary_20kg_equals_1000_points
      result = ExemptionCalculator.new.calculate([item("UN1394", 20)]) # TC1 x 50
      assert_equal 1000, result.points
      assert result.eligible?
    end

    def test_points_over_limit_blocks_exemption
      result = ExemptionCalculator.new.calculate([item("UN1394", 21)])
      assert_equal 1050, result.points
      refute result.eligible?
      assert_includes result.blockers.map { |b| b[:code] }, "POINTS_EXCEEDED"
    end

    def test_mixed_categories_sum_points
      # TC3 x5 + TC4 x1
      result = ExemptionCalculator.new.calculate([
        item("UN2810", 100), # TC3 => 500
        item("UN1944", 400)  # TC4 => 400
      ])
      assert_equal 900, result.points
      assert result.eligible?
    end

    def test_limited_quantity_uses_gross_mass_cap_not_points
      result = ExemptionCalculator.new.calculate([
        item("UN1203", 7000, packing: "limited"),
        item("UN1789", 500, packing: "limited")
      ])
      assert_equal 0, result.points
      assert_equal 7500, result.lq_gross_kg
      assert result.eligible?
    end

    def test_limited_quantity_over_8t_blocks
      result = ExemptionCalculator.new.calculate([
        item("UN1203", 8001, packing: "limited")
      ])
      refute result.eligible?
      assert_includes result.blockers.map { |b| b[:code] }, "LQ_GROSS_EXCEEDED"
    end

    def test_excepted_quantity_uses_package_count
      result = ExemptionCalculator.new.calculate([
        item("UN3480", 0, packing: "excepted", packages: 900)
      ])
      assert_equal 900, result.eq_packages
      assert result.eligible?

      over = ExemptionCalculator.new.calculate([
        item("UN3480", 0, packing: "excepted", packages: 1001)
      ])
      refute over.eligible?
      assert_includes over.blockers.map { |b| b[:code] }, "EQ_PACKAGES_EXCEEDED"
    end
  end
end
