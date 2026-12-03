# frozen_string_literal: true

require_relative "test_helper"

module DgLoading
  class SegregationTableTest < TestCase
    def test_same_key_defaults_allow
      r = segregation.lookup("3", "3")
      assert_equal "allow", r.rule
      assert r.allowed?
    end

    def test_exact_pair_order_independent
      r1 = segregation.lookup("3", "4.2")
      r2 = segregation.lookup("4.2", "3")
      assert_equal "separate_1", r1.rule
      assert_equal r1.rule, r2.rule
      assert_equal "pair", r1.matched_by
    end

    def test_forbidden_pair_4_2_vs_5_1
      r = segregation.lookup("4.2", "5.1")
      assert_equal "forbid", r.rule
      refute r.allowed?
    end

    def test_toxic_vs_infectious_forbidden
      r = segregation.lookup("6.1", "6.2")
      assert_equal "forbid", r.rule
    end

    def test_wildcard_for_high_explosive_against_non_explosive
      r = segregation.lookup("1.1", "3")
      assert_equal "forbid", r.rule
      assert_equal "wildcard", r.matched_by
    end

    def test_wildcard_for_low_explosive_is_separation_2
      r = segregation.lookup("1.4", "9")
      assert_equal "separate_2", r.rule
      assert_equal "wildcard", r.matched_by
    end

    def test_radioactive_wildcard_with_any_other_class
      r = segregation.lookup("9", "7")
      assert_equal "separate_2", r.rule
    end

    def test_unknown_pair_defaults_allow
      r = segregation.lookup("2.2", "9")
      assert_equal "allow", r.rule
      assert_equal "default", r.matched_by
    end

    def test_compare_cartesian_takes_worst_with_subsidiary_risk
      # UN2014 键 [5.1, 8] 对 UN1361 键 [4.2]：
      # 4.2/5.1 = forbid，4.2/8 = separate_1，最严应为 forbid
      worst = segregation.compare(%w[5.1 8], %w[4.2])
      assert_equal "forbid", worst.rule
    end

    def test_compare_ordinary_flammable_vs_corrosive_is_separation_1
      worst = segregation.compare(["3"], ["8"])
      assert_equal "separate_1", worst.rule
    end

    def test_rule_rank_ordering
      assert SegregationTable::RULE_RANK["forbid"] >
             SegregationTable::RULE_RANK["separate_2"]
      assert SegregationTable::RULE_RANK["separate_2"] >
             SegregationTable::RULE_RANK["separate_1"]
    end
  end
end
