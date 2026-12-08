# Fase 4 de Captain: cuando el agente no tiene la respuesta, pregunta al equipo en Zoho Cliq.
# - captain_team_questions guarda cada pregunta, su respuesta y cómo se entregó.
# - captain_developments gana la configuración por desarrollo: activar preguntas al equipo,
#   tiempo límite y la persona que recibe los handoffs cuando nadie está en línea.
class CreateCaptainTeamQuestions < ActiveRecord::Migration[7.1]
  def change
    create_team_questions
    add_development_settings
  end

  private

  def create_team_questions
    create_table :captain_team_questions do |t|
      t.references :account, null: false, foreign_key: true
      t.references :assistant, null: false, foreign_key: { to_table: :captain_assistants, on_delete: :cascade }
      t.references :conversation, null: false, foreign_key: { on_delete: :cascade }
      t.references :development, foreign_key: { to_table: :captain_developments, on_delete: :nullify }
      t.references :assistant_response, foreign_key: { to_table: :captain_assistant_responses, on_delete: :nullify }
      t.text :question, null: false
      t.text :answer
      t.string :answered_by
      t.string :token, null: false
      t.integer :status, null: false, default: 0
      t.integer :delivery, null: false, default: 0
      t.datetime :expires_at, null: false
      t.datetime :answered_at
      t.string :last_error
      t.timestamps
    end
    add_index :captain_team_questions, :token, unique: true
    add_index :captain_team_questions, [:conversation_id, :status]
  end

  def add_development_settings
    change_table :captain_developments, bulk: true do |t|
      t.boolean :team_questions_enabled, null: false, default: false
      t.integer :team_question_timeout_minutes, null: false, default: 240
      t.references :handoff_assignee, foreign_key: { to_table: :users, on_delete: :nullify }
    end
  end
end
