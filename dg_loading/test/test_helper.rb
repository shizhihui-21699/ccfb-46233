# frozen_string_literal: true

require "json"
require "minitest/autorun"
require_relative "../lib/dg_loading"

module DgLoading
  class TestCase < Minitest::Test
    def catalog
      @catalog ||= UnCatalog.load_default
    end

    def segregation
      @segregation ||= SegregationTable.load_default
    end

    def validator
      @validator ||= LoadingValidator.new
    end

    # 构造一台资质齐全的车辆，测试按需删减字段
    def full_vehicle(overrides = {})
      base = {
        plate: "京A-TEST", approvals: %w[FL OX AT],
        classes_allowed: %w[1 2 3 4 5 6 7 8 9], max_load_kg: 20_000
      }
      Vehicle.new(**base.merge(overrides))
    end

    def full_escort(overrides = {})
      base = {
        name: "测试押运员",
        qual_classes: %w[1 2 3 4 5 6 7 8 9],
        specials: %w[explosive radioactive infectious toxic_gas highly_toxic]
      }
      Escort.new(**base.merge(overrides))
    end

    def cargo(un, qty, packing: "regular", packages: nil)
      h = {un: un, quantity_kg: qty, packing: packing}
      h[:packages] = packages unless packages.nil?
      h
    end

    def payload(cargoes, vehicle: full_vehicle, escort: full_escort)
      {cargoes: cargoes, vehicle: vehicle.to_h, escort: escort.to_h}
    end

    def codes(findings)
      findings.map(&:code)
    end
  end
end
