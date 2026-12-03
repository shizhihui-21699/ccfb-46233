# frozen_string_literal: true

module DgLoading
  class Error < StandardError; end

  # 输入数据结构错误（缺字段、单位非法等），区别于规则校验不通过
  class InputError < Error; end

  # 目录或规则表数据文件本身有问题
  class DataError < Error; end
end
