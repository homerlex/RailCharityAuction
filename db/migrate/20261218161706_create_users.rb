class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :name, null: false
      t.string :email_address, null: false
      t.string :password_digest, null: false
      t.string :role, null: false, default: "bidder"
      t.boolean :must_change_password, null: false, default: false

      t.timestamps
    end
    add_index :users, :email_address, unique: true
    add_index :users, :role
    add_check_constraint :users, "role IN ('bidder', 'admin')", name: "users_role_check"
  end
end
