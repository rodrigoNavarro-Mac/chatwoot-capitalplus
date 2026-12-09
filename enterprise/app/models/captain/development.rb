# Ficha de un desarrollo inmobiliario para el agente de IA (Captain).
#
# La información base vive en las variables del bot de flujos (`agent_bot.bot_config['variables']`),
# que es la misma fuente que usa `Inbox#development_key`, Zoho y Revenue Intelligence. La ficha solo
# agrega lo que el bot no tiene (`extra_details` + `notes`). Todo se renderiza a un markdown
# determinista que se sincroniza como un Captain::Document del asistente, del cual Captain genera
# las FAQs que consulta con `faq_lookup`.
class Captain::Development < ApplicationRecord
  self.table_name = 'captain_developments'
  include Concerns::CaptainDevelopmentMaterials

  MAX_KNOWLEDGE_LENGTH = Concerns::CaptainMarkdownDocumentable::MARKDOWN_MAX_LENGTH

  # Variables del bot que no son conocimiento para el cliente (el nombre va como título y las
  # demás son textos operativos del flujo que confundirían al agente).
  EXCLUDED_VARIABLES = %w[desarrollo atencion horario].freeze

  VARIABLE_LABELS = {
    'ciudad' => 'Ciudad',
    'zona' => 'Zona',
    'ubicacion' => 'Ubicación',
    'lotes' => 'Producto',
    'lote' => 'Lote disponible',
    'modelos' => 'Superficies',
    'superficie' => 'Superficie',
    'precio_desde' => 'Precio desde',
    'precio_total' => 'Precio total',
    'mensualidad_desde' => 'Mensualidad desde',
    'plusvalia' => 'Plusvalía',
    'amenidades' => 'Amenidades',
    'caracteristicas' => 'Características',
    'entorno' => 'Entorno',
    'entrega' => 'Entrega',
    'estatus_legal' => 'Estatus legal',
    'telefono' => 'Teléfono de contacto',
    'sitio_web' => 'Sitio web'
  }.freeze

  EXTRA_DETAIL_FIELDS = {
    'formas_pago' => 'Formas de pago',
    'enganche' => 'Enganche',
    'creditos_aceptados' => 'Créditos aceptados',
    'disponibilidad' => 'Disponibilidad',
    'fecha_entrega_detalle' => 'Fecha de entrega',
    'brochure_url' => 'Brochure',
    'maps_url' => 'Ubicación en mapa'
  }.freeze
  TIPOLOGIA_FIELDS = %w[nombre m2 precio].freeze
  TEAM_QUESTION_TIMEOUT_RANGE = (5..4320) # 5 minutos a 3 días

  belongs_to :account
  belongs_to :agent_bot, inverse_of: :captain_development
  belongs_to :assistant, class_name: 'Captain::Assistant', optional: true
  belongs_to :document, class_name: 'Captain::Document', optional: true
  belongs_to :handoff_assignee, class_name: 'User', optional: true
  # El inbox de WhatsApp del desarrollo. Junto con `development_key` (el "Desarrollo" como lo conoce Zoho)
  # es lo que usa Inbox#development_key, así ya no depende de que el bot de flujos siga ligado al inbox.
  belongs_to :inbox, optional: true
  has_many :team_questions, class_name: 'Captain::TeamQuestion', dependent: :nullify

  enum :sync_status, { pending: 0, synced: 1, failed: 2 }, prefix: :sync

  validates :agent_bot_id, uniqueness: true
  validates :inbox_id, uniqueness: true, allow_nil: true
  validate :inbox_belongs_to_account
  validate :agent_bot_belongs_to_account, :assistant_belongs_to_account
  validate :extra_details_shape
  validate :knowledge_within_limit
  validate :pilot_phone_numbers_format
  validate :handoff_assignee_belongs_to_account
  validates :team_question_timeout_minutes, inclusion: { in: TEAM_QUESTION_TIMEOUT_RANGE }

  before_validation :ensure_account_id
  before_validation :default_inbox_and_key, on: :create
  after_commit :enqueue_sync, on: [:create, :update], if: :knowledge_changed?
  after_destroy_commit :destroy_document

  scope :ordered, -> { order(:id) }

  # El desarrollo que atiende una conversación: el del bot de flujos del inbox (también cuando ese bot
  # ya quedó inactivo tras el corte a Captain) y, si no hay, el primero del asistente.
  def self.for_conversation(conversation, assistant: nil)
    development = for_inbox(conversation&.inbox)
    return development if development.present?
    return if assistant.blank?

    where(assistant_id: assistant.id).ordered.first
  end

  # La ficha ligada al inbox y, si no hay, la de su bot de flujos (fichas anteriores a la liga directa).
  def self.for_inbox(inbox)
    return if inbox.blank?

    inbox.captain_development || inbox.agent_bot&.captain_development
  end

  # Preguntar al equipo en Cliq solo si algún desarrollo del asistente lo tiene activo y Cliq está configurado.
  def self.team_questions_available_for?(assistant)
    exists?(assistant_id: assistant.id, active: true, team_questions_enabled: true) &&
      Captain::Cliq::PostQuestionService.configured?
  end

  def team_questions_available?
    active? && team_questions_enabled? && Captain::Cliq::PostQuestionService.configured?
  end

  def name
    development_key.presence || bot_variables_raw['desarrollo'].presence || agent_bot&.name
  end

  def bot_variables
    bot_variables_raw.reject { |key, value| key.start_with?('_') || EXCLUDED_VARIABLES.include?(key) || value.blank? }
  end

  def to_knowledge_markdown
    sections = ["# Desarrollo #{name}"]
    sections << markdown_section('Datos generales', bot_variable_lines)
    sections << markdown_section('Información adicional', extra_detail_lines)
    sections << markdown_section('Tipologías', tipologia_lines)
    sections << "## Notas\n#{notes.strip}" if notes.present?
    sections.compact.join("\n\n")
  end

  # Modo piloto: con teléfonos en la lista, el bot de flujos sigue atendiendo a todos y solo esos
  # contactos los atiende el asistente (ver Captain::Developments::PilotRouter). Sin lista y con el inbox
  # ya cambiado a Captain (rake captain:switch_inbox), Captain atiende a todos.
  def pilot_mode?
    pilot_phone_numbers.any?
  end

  def pilot_contact?(contact)
    phone = self.class.comparable_phone(contact&.phone_number)
    phone.present? && pilot_phone_numbers.any? { |number| self.class.comparable_phone(number) == phone }
  end

  # Últimos 10 dígitos: iguala +52 55..., 52 1 55..., 55 ... y formatos con guiones o espacios.
  def self.comparable_phone(number)
    number.to_s.gsub(/\D/, '').last(10).presence
  end

  def enqueue_sync
    Captain::Developments::SyncJob.perform_later(self)
  end

  private

  def bot_variables_raw
    (agent_bot&.bot_config || {}).fetch('variables', {}).to_h.transform_keys(&:to_s)
  end

  # Orden fijo (las conocidas en el orden de VARIABLE_LABELS y luego el resto alfabético): jsonb no
  # conserva el orden de las llaves y un orden distinto cambiaría el texto y regeneraría las FAQs.
  def bot_variable_lines
    known_order = VARIABLE_LABELS.keys
    bot_variables.sort_by { |key, _| [known_order.index(key) || known_order.size, key] }
                 .map { |key, value| "- #{VARIABLE_LABELS[key] || key.humanize}: #{value.to_s.strip}" }
  end

  def extra_detail_lines
    EXTRA_DETAIL_FIELDS.filter_map do |key, label|
      value = extra_details[key]
      "- #{label}: #{value.to_s.strip}" if value.present?
    end
  end

  def tipologia_lines
    Array(extra_details['tipologias']).filter_map do |tipologia|
      parts = [tipologia['nombre'], tipologia['m2'].presence && "#{tipologia['m2']} m²", tipologia['precio']].compact_blank
      "- #{parts.join(' · ')}" if parts.any?
    end
  end

  def markdown_section(title, lines)
    return if lines.empty?

    "## #{title}\n#{lines.join("\n")}"
  end

  def knowledge_changed?
    previous_changes.keys.intersect?(%w[id extra_details notes active assistant_id agent_bot_id development_key])
  end

  def destroy_document
    document&.destroy
  end

  def ensure_account_id
    self.account_id ||= agent_bot&.account_id
    self.extra_details = extra_details.to_h.deep_stringify_keys if extra_details.respond_to?(:to_h)
    self.pilot_phone_numbers = Array(pilot_phone_numbers).map { |number| number.to_s.strip }.compact_blank.uniq
  end

  # Al crear la ficha: el desarrollo y el inbox salen del bot de flujos (lo que ya usan Zoho y los reportes).
  def default_inbox_and_key
    self.development_key = development_key.to_s.strip.presence || bot_variables_raw['desarrollo'].presence
    self.inbox ||= agent_bot&.agent_bot_inboxes&.order(:id)&.first&.inbox
  end

  def inbox_belongs_to_account
    errors.add(:inbox, :invalid) if inbox.present? && inbox.account_id != account_id
  end

  def agent_bot_belongs_to_account
    return if agent_bot.blank? || agent_bot.account_id == account_id

    errors.add(:agent_bot, :invalid)
  end

  def assistant_belongs_to_account
    return if assistant.blank? || assistant.account_id == account_id

    errors.add(:assistant, :invalid)
  end

  def extra_details_shape
    return errors.add(:extra_details, :invalid) unless extra_details.is_a?(Hash)

    unknown = extra_details.keys.map(&:to_s) - EXTRA_DETAIL_FIELDS.keys - ['tipologias']
    errors.add(:extra_details, "contiene campos desconocidos: #{unknown.join(', ')}") if unknown.any?
    errors.add(:extra_details, 'tipologías inválidas') unless valid_tipologias?(extra_details['tipologias'])
  end

  def valid_tipologias?(tipologias)
    return true if tipologias.nil?
    return false unless tipologias.is_a?(Array)

    tipologias.all? { |tipologia| tipologia.is_a?(Hash) && (tipologia.keys.map(&:to_s) - TIPOLOGIA_FIELDS).empty? }
  end

  def pilot_phone_numbers_format
    invalid = pilot_phone_numbers.reject { |number| number.gsub(/\D/, '').length >= 10 }
    errors.add(:pilot_phone_numbers, "inválidos: #{invalid.join(', ')}") if invalid.any?
  end

  def handoff_assignee_belongs_to_account
    return if handoff_assignee.blank? || account&.users&.exists?(handoff_assignee.id)

    errors.add(:handoff_assignee, :invalid)
  end

  def knowledge_within_limit
    return if to_knowledge_markdown.length <= MAX_KNOWLEDGE_LENGTH

    errors.add(:base, "La ficha excede #{MAX_KNOWLEDGE_LENGTH} caracteres; resume las notas o la información adicional")
  end
end
