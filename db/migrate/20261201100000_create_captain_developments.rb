class CreateCaptainDevelopments < ActiveRecord::Migration[7.1]
  def change
    create_table :captain_developments do |t|
      t.references :account, null: false, foreign_key: true
      t.references :agent_bot, null: false, foreign_key: true, index: { unique: true }
      t.references :assistant, foreign_key: { to_table: :captain_assistants, on_delete: :nullify }
      t.references :document, foreign_key: { to_table: :captain_documents, on_delete: :nullify }
      t.boolean :active, null: false, default: true
      t.jsonb :extra_details, null: false, default: {}
      t.text :notes
      t.integer :sync_status, null: false, default: 0
      t.datetime :last_synced_at
      t.text :last_sync_error

      t.timestamps
    end
  end
end
