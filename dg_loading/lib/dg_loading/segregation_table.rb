# frozen_string_literal: true

require "yaml"

module DgLoading
  # 隔离规则表。
  #
  # 两种货物各自带若干隔离键（主项别 + 次要危险性项别），
  # 对两侧键做笛卡尔积逐对查表，取最严结果。
  # 查表顺序：精确配对 -> 跨大类通配 -> 同键默认 allow -> 默认 allow。
  class SegregationTable
    RULE_RANK = { "allow" => 0, "separate_1" => 1, "separate_2" => 2, "forbid" => 3 }.freeze
    RULE_LABEL = {
      "allow" => "允许同车",
      "separate_1" => "隔离1（间距至少1m或不同隔间）",
      "separate_2" => "隔离2（完整隔板/独立舱室，间距至少2m）",
      "forbid" => "禁止同车"
    }.freeze

    class RuleResult < Struct.new(:rule, :matched_by, :key_a, :key_b, keyword_init: true)
      def label
        RULE_LABEL.fetch(rule, rule)
      end

      def allowed?
        rule != "forbid"
      end

      def separation_required?
        rule == "separate_1" || rule == "separate_2"
      end
    end

    def self.load_default
      path = File.expand_path("../../data/segregation.yml", __dir__)
      new(path)
    end

    def initialize(yml_path)
      raw = YAML.safe_load(File.read(yml_path), permitted_classes: [Symbol], aliases: true)
      @rank_order = Array(raw["key_rank"]).map(&:to_s)
      @rank = {}
      @rank_order.each_with_index { |k, i| @rank[k] = i }

      @pairs = {}
      Array(raw["pairs"]).each do |p|
        a, b, rule = p["a"].to_s, p["b"].to_s, p["rule"].to_s
        validate_rule!(rule, a, b)
        @pairs[canonical(a, b)] = rule
      end

      @wildcards = {}
      Array(raw["wildcards"]).each do |w|
        key, rule = w["key"].to_s, w["rule"].to_s
        validate_rule!(rule, key, "*")
        @wildcards[key] = rule
      end
    rescue Errno::ENOENT => e
      raise DataError, "隔离规则文件不存在: #{yml_path} (#{e.message})"
    rescue Psych::SyntaxError => e
      raise DataError, "隔离规则 YAML 解析失败: #{e.message}"
    end

    # 两个货物（按 seg_keys 笛卡尔积）的综合隔离结论
    # @param keys_a [Array<String>]
    # @param keys_b [Array<String>]
    # @return [RuleResult] 最严的一条
    def compare(keys_a, keys_b)
      worst = nil
      keys_a.each do |ka|
        keys_b.each do |kb|
          r = lookup(ka, kb)
          worst = r if worst.nil? || RULE_RANK.fetch(r.rule, 0) > RULE_RANK.fetch(worst.rule, 0)
        end
      end
      worst || RuleResult.new(rule: "allow", matched_by: "default", key_a: nil, key_b: nil)
    end

    # 单对隔离键查表
    # @return [RuleResult]
    def lookup(a, b)
      if a == b
        # 同项别之间默认允许（目录层不重复配相容组细节，见 README 简化假设）
        return RuleResult.new(rule: @pairs[canonical(a, b)] || "allow",
                              matched_by: "same_key", key_a: a, key_b: b)
      end

      ck = canonical(a, b)
      if @pairs.key?(ck)
        return RuleResult.new(rule: @pairs[ck], matched_by: "pair", key_a: a, key_b: b)
      end

      if different_major_class?(a, b)
        wa = @wildcards[a]
        wb = @wildcards[b]
        if wa || wb
          rule = [wa, wb].compact.max_by { |r| RULE_RANK.fetch(r, 0) }
          return RuleResult.new(rule: rule, matched_by: "wildcard", key_a: a, key_b: b)
        end
      end

      RuleResult.new(rule: "allow", matched_by: "default", key_a: a, key_b: b)
    end

    private

    def validate_rule!(rule, a, b)
      return if RULE_RANK.key?(rule)

      raise DataError, "隔离规则表存在未知规则 #{rule.inspect}（#{a}/#{b}），允许值: #{RULE_RANK.keys.join(', ')}"
    end

    # 归一化配对顺序，使查表与输入顺序无关
    def canonical(a, b)
      ra = @rank.fetch(a, 999)
      rb = @rank.fetch(b, 999)
      ra <= rb ? "#{a}|#{b}" : "#{b}|#{a}"
    end

    # 大类 = 项别编号小数点前的部分，如 2.1/2.3 同属第 2 类
    def different_major_class?(a, b)
      a.to_s.split(".").first != b.to_s.split(".").first
    end
  end
end