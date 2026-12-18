module Admin
  # Promotes and demotes users from the back office (the only place `role` changes through the web).
  # Every change locks all admin rows in id order first, so two changes run one after the other, and
  # each one rechecks, against the current admins, that the acting user is still an admin and that at
  # least one admin remains. Without this, two admins demoting each other at the same moment could
  # both pass the "not the last admin" check and leave nobody able to administer the site.
  module Roles
    class Error < StandardError; end

    module_function

    def promote(user, by:)
      change(user, by: by) do
        user.update!(role: :admin) unless user.admin?
      end
    end

    def demote(user, by:)
      change(user, by: by) do |admins|
        raise Error, "You can't demote yourself." if user.id == by.id
        raise Error, "#{user.name} isn't an admin." unless admins.any? { |admin| admin.id == user.id }
        raise Error, "You can't demote the last admin." if admins.size <= 1

        user.update!(role: :bidder)
      end
    end

    def change(user, by:)
      User.transaction do
        # Re-evaluated after waiting on a lock, so a row demoted by a change that committed first drops out.
        admins = User.admin.order(:id).lock.to_a
        raise Error, "You're no longer an admin." unless admins.any? { |admin| admin.id == by.id }

        user.reload
        yield admins
      end
      user
    end
  end
end
