class AddAgentMaterialsToCaptainDevelopments < ActiveRecord::Migration[7.1]
  def change
    # [{ "label" => "Brochure", "template_name" => "wa_segundo_intento" }]: material que el agente puede mandar,
    # tomado del archivo de la plantilla en el inbox (WhatsappTemplateInboxAssignment).
    add_column :captain_developments, :agent_materials, :jsonb, default: [], null: false
  end
end
