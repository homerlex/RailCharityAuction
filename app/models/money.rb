# Formats integer cents. Money is never stored or computed as a float.
module Money
  module_function

  # 123456 => "$1,234.56"
  def format(cents)
    return "" if cents.nil?

    sign = cents.negative? ? "-" : ""
    dollars, rem = cents.abs.divmod(100)
    "#{sign}$#{dollars.to_s.reverse.scan(/\d{1,3}/).join(',').reverse}.#{rem.to_s.rjust(2, '0')}"
  end
end
