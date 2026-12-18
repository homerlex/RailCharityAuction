require "test_helper"

# Two admins demote each other at the same moment. Needs real transactions and its own cleanup.
class AdminRolesConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @a = create_user(name: "Admin A", role: :admin)
    @b = create_user(name: "Admin B", role: :admin)
  end

  teardown { User.where(id: [ @a.id, @b.id ]).delete_all }

  test "only one of two crossed demotions goes through" do
    gate = Queue.new
    threads = [ [ @a, @b ], [ @b, @a ] ].map do |actor, target|
      Thread.new do
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection do
          Admin::Roles.demote(User.find(target.id), by: User.find(actor.id))
          :ok
        rescue Admin::Roles::Error => e
          e.message
        end
      end
    end
    2.times { gate << true }
    outcomes = threads.map(&:value)

    assert_equal 1, outcomes.count(:ok), outcomes.inspect
    assert_includes outcomes, "You're no longer an admin."
    assert_equal 1, User.where(id: [ @a.id, @b.id ], role: "admin").count
  end
end
