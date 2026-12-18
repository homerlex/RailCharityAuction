module Orders
  # Admin cancels an unpaid order (v1 does not offer the item to the next bidder).
  module Cancel
    class Error < StandardError; end

    module_function

    def call(order)
      order.with_lock do
        raise Error, "Only unpaid orders can be cancelled." unless order.payable?

        order.transition_to!(:cancelled)
      end
      order
    end
  end
end
