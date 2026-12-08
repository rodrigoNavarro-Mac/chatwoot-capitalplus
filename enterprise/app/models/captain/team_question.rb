# Pregunta que el agente (Captain) hizo al equipo en Zoho Cliq porque no tenía la respuesta.
#
# Ciclo de vida:
# - pending: publicada en Cliq, esperando respuesta hasta `expires_at`.
# - answered: el equipo respondió (a tiempo o tarde); la respuesta queda como FAQ aprobada.
# - expired: venció sin respuesta; la conversación pasó a un asesor. Una respuesta tardía la
#   mueve a answered y se entrega como nota privada.
# - failed: no se pudo publicar en Cliq.
#
# `delivery` dice cómo llegó la respuesta: al cliente (mensaje del agente) o como nota para el asesor.
class Captain::TeamQuestion < ApplicationRecord
  self.table_name = 'captain_team_questions'

  MAX_PENDING_PER_CONVERSATION = 3

  belongs_to :account
  belongs_to :assistant, class_name: 'Captain::Assistant'
  belongs_to :conversation, class_name: '::Conversation'
  belongs_to :development, class_name: 'Captain::Development', optional: true
  belongs_to :assistant_response, class_name: 'Captain::AssistantResponse', optional: true

  enum :status, { pending: 0, answered: 1, expired: 2, failed: 3 }
  enum :delivery, { undelivered: 0, to_customer: 1, as_note: 2 }, prefix: :delivered

  validates :question, presence: true
  validates :token, presence: true, uniqueness: true
  validates :expires_at, presence: true

  before_validation :ensure_token, on: :create
  before_validation :ensure_account_id, on: :create

  scope :open_for, ->(conversation) { where(conversation: conversation, status: :pending) }

  def self.normalize_question(text)
    text.to_s.downcase.gsub(/[^[:alnum:]\s]/, '').squish
  end

  # Referencia corta y legible para el mensaje de Cliq; el formulario la manda de regreso.
  def reference
    "Q-#{token}"
  end

  def answerable?
    pending? || expired?
  end

  private

  def ensure_token
    self.token ||= SecureRandom.alphanumeric(10)
  end

  def ensure_account_id
    self.account_id ||= assistant&.account_id
  end
end
