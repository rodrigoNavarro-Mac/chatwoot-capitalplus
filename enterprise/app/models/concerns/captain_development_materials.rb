# Material de ventas que el agente puede mandar (brochure, master plan, ficha técnica...). No guarda archivos:
# cada material apunta a una plantilla de WhatsApp del inbox del desarrollo y usa el archivo que ya tiene
# configurado en Ajustes > Inbox > Configuración (WhatsappTemplateInboxAssignment), el mismo de las cadencias.
module Concerns::CaptainDevelopmentMaterials
  extend ActiveSupport::Concern

  MAX_AGENT_MATERIALS = 10

  included do
    before_validation :normalize_agent_materials
    validate :agent_materials_shape
  end

  class_methods do
    # Tools de ventas que dependen de la configuración de las fichas del asistente.
    def optional_sales_tool_ids(assistant)
      tool_ids = []
      tool_ids << 'ask_team' if team_questions_available_for?(assistant)
      tool_ids << 'send_material' if materials_available_for?(assistant)
      tool_ids
    end

    def materials_available_for?(assistant)
      where(assistant_id: assistant.id, active: true).where('jsonb_array_length(agent_materials) > 0').exists?
    end

    # Nombres de los materiales de los desarrollos del asistente (van en la descripción del tool).
    def material_labels_for(assistant)
      where(assistant_id: assistant.id, active: true).flat_map { |development| development.materials.pluck(:label) }.uniq
    end
  end

  # Plantillas del inbox que tienen archivo: lo que se puede elegir como material.
  def available_materials
    return [] if inbox.blank?

    inbox.whatsapp_template_inbox_assignments.where.not(media_url: [nil, '']).order(:template_name)
         .map { |assignment| { template_name: assignment.template_name, media_name: assignment.media_name, media_url: assignment.media_url } }
  end

  # Materiales configurados con su archivo resuelto; los que ya no tienen archivo se omiten.
  def materials
    by_template = available_materials.index_by { |material| material[:template_name] }
    agent_materials.filter_map do |material|
      file = by_template[material['template_name']]
      file&.merge(label: material['label'])
    end
  end

  def material_for(label)
    materials.find { |material| material[:label].casecmp?(label.to_s.strip) }
  end

  private

  def normalize_agent_materials
    self.agent_materials = Array(agent_materials).filter_map do |material|
      next unless material.respond_to?(:to_h)

      material = material.to_h.stringify_keys
      { 'label' => material['label'].to_s.strip, 'template_name' => material['template_name'].to_s.strip }
    end
  end

  def agent_materials_shape
    return errors.add(:agent_materials, "máximo #{MAX_AGENT_MATERIALS}") if agent_materials.size > MAX_AGENT_MATERIALS
    return errors.add(:agent_materials, 'cada material necesita nombre y plantilla') if agent_materials.any? { |m| m.values.any?(&:blank?) }

    labels = agent_materials.map { |material| material['label'].downcase }
    errors.add(:agent_materials, 'tienen nombres repetidos') if labels.uniq.size != labels.size
    agent_materials_with_file
  end

  def agent_materials_with_file
    unknown = agent_materials.pluck('template_name') - available_materials.pluck(:template_name)
    errors.add(:agent_materials, "sin archivo en el inbox: #{unknown.join(', ')}") if unknown.any?
  end
end
