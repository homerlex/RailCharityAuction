# Adds dollar-string accessors (e.g. `starting_price`) on top of integer `*_cents` columns,
# so forms can take "12.50" while the database only ever stores integer cents.
module MoneyAttributes
  extend ActiveSupport::Concern

  class_methods do
    def money_attribute(*names)
      names.each do |name|
        cents = "#{name}_cents"

        define_method(name) do
          value = self[cents]
          value.nil? ? nil : format("%.2f", value / 100r)
        end

        define_method("#{name}=") do |input|
          self[cents] = MoneyAttributes.parse_cents(input)
        end
      end
    end
  end

  # "12.5" => 1250, "$1,000" => 100000, "" => nil. Invalid input becomes -1, which fails validation.
  def self.parse_cents(input)
    return nil if input.blank?
    return input * 100 if input.is_a?(Integer)

    cleaned = input.to_s.delete("$, ")
    return -1 unless cleaned.match?(/\A\d+(\.\d{1,2})?\z/)

    (BigDecimal(cleaned) * 100).to_i
  end
end
