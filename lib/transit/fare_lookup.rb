# frozen_string_literal: true

module Transit
  # 票價查詢 by transport mode: pick a place / route and the origin and
  # destination from dropdowns, get the fare. Each mode's provider lists the
  # `steps` (dropdowns, in order), the `choices` of a step given the earlier
  # picks, and the `quote` once every step is picked. A fare is only ever
  # read from data (TDX tables, TDX on demand, or CSV a person supplied);
  # when there is none the quote says so instead of guessing.
  module FareLookup
    MODES = %w[metro tra hsr bus ferry flight].freeze

    # TDX FareClass → passenger key (see locale fare_lookup.passenger).
    CLASS_KEYS = {
      1 => "adult", 2 => "student", 3 => "child", 4 => "senior", 5 => "disabled",
      6 => "disabled_child", 7 => "disabled_companion", 9 => "half"
    }.freeze

    module_function

    def provider(mode)
      case mode.to_s
      when "metro" then Providers::Metro.new
      when "tra" then Providers::Tra.new
      when "hsr" then Providers::Hsr.new
      when "bus" then Providers::Bus.new
      when "ferry" then Providers::Ferry.new
      when "flight" then Providers::Flight.new
      end
    end

    def steps(mode)
      provider(mode)&.steps || []
    end
  end
end
