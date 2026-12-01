class AddPilotPhoneNumbersToCaptainDevelopments < ActiveRecord::Migration[7.1]
  def change
    add_column :captain_developments, :pilot_phone_numbers, :string, array: true, null: false, default: []
  end
end
