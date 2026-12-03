# frozen_string_literal: true

require_relative "test_helper"

module DgLoading
  class UnCatalogTest < TestCase
    def test_lookup_known_un_returns_full_classification
      rec = catalog.find("UN1203")
      refute_nil rec
      assert_equal "UN1203", rec.un
      assert_equal "3", rec.klass
      assert_equal "3", rec.division
      assert_equal "II", rec.packing_group
      assert_equal 2, rec.transport_category
      assert_equal "1L", rec.lq
      assert_equal "E2", rec.eq
      assert_equal ["3"], rec.seg_keys
    end

    def test_lookup_normalizes_input_formats
      refute_nil catalog.find("1203")
      refute_nil catalog.find("un1203")
      refute_nil catalog.find(" un 1203 ")
      assert_equal "UN1203", catalog.normalize_un("1203")
    end

    def test_division_and_subsidiary_risk_keys
      rec = catalog.find("UN2014") # 过氧化氢 5.1(8)
      assert_equal "5", rec.klass
      assert_equal "5.1(8)", rec.division
      assert_equal %w[5.1 8], rec.seg_keys
    end

    def test_explosive_record_has_no_packing_group
      rec = catalog.find("UN0027")
      assert_nil rec.packing_group
      assert_equal 1, rec.transport_category
      assert_includes rec.escort_special, "explosive"
    end

    def test_lookup_unknown_un_returns_nil_fail_closed
      assert_nil catalog.find("UN9999")
      assert_nil catalog.find("UN0000")
    end

    def test_highly_toxic_flag
      assert catalog.find("UN1613").highly_toxic?
      refute catalog.find("UN1203").highly_toxic?
    end
  end
end
