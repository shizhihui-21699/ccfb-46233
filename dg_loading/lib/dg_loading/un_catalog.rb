# frozen_string_literal: true

require "yaml"

module DgLoading
  # UN 编号目录：把 UN 编号映射到类别/项别/包装类别等静态属性。
  # fail-closed：目录中查不到的编号返回 nil，由上层产出 UN_NOT_FOUND 违规，绝不猜分类。
  class UnCatalog
    # 目录记录，字段与 data/un_catalog.yml 一一对应
    Record = Struct.new(
      :un, :name, :klass, :division, :packing_group,
      :transport_category, :lq, :eq, :seg_keys,
      :escort_special, :highly_toxic,
      keyword_init: true
    ) do
      def highly_toxic?
        !!highly_toxic
      end
    end

    def self.load_default
      path = File.expand_path("../../data/un_catalog.yml", __dir__)
      new(path)
    end

    # @param yml_path [String] UN 目录 YAML 路径
    def initialize(yml_path)
      raw = YAML.safe_load(File.read(yml_path), permitted_classes: [Symbol], aliases: true)
      entries = raw["entries"] || []
      @by_un = {}
      entries.each do |h|
        un = normalize_un(h["un"])
        @by_un[un] = Record.new(
          un: un,
          name: h["name"],
          klass: h["klass"].to_s,
          division: h["division"].to_s,
          packing_group: h["packing_group"],
          transport_category: h["transport_category"],
          lq: h["lq"],
          eq: h["eq"],
          seg_keys: Array(h["seg_keys"]).map(&:to_s),
          escort_special: Array(h["escort_special"]).map(&:to_s),
          highly_toxic: h["highly_toxic"] == true
        )
      end
    rescue Errno::ENOENT => e
      raise DataError, "UN 目录文件不存在: #{yml_path} (#{e.message})"
    rescue Psych::SyntaxError => e
      raise DataError, "UN 目录 YAML 解析失败: #{e.message}"
    end

    # @param un [String] 形如 "UN1203" / "1203"
    # @return [Record, nil]
    def find(un)
      @by_un[normalize_un(un)]
    end

    def size
      @by_un.size
    end

    # 把各种写法统一成 UNxxxx（去掉空格，补足前缀）
    def normalize_un(un)
      s = un.to_s.strip.upcase.gsub(/\s+/, "")
      s = "UN#{s}" unless s.start_with?("UN")
      s
    end
  end
end
