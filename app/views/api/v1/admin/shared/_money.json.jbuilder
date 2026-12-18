# Money appears as both integer cents and a formatted string.
json.set! "#{name}_cents", cents
json.set! name, cents.nil? ? nil : Money.format(cents)
