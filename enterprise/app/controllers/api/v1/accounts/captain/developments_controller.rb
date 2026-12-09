class Api::V1::Accounts::Captain::DevelopmentsController < Api::V1::Accounts::BaseController
  before_action -> { check_authorization(Captain::Development) }
  before_action :set_development, only: [:show, :update, :destroy, :resync, :go_live, :rollback]

  def index
    @developments = account_developments.includes(:agent_bot, :assistant, document: :responses).ordered
  end

  def show; end

  def create
    @development = account_developments.create!(development_params.merge(agent_bot: account_flow_bots.find(params[:development][:agent_bot_id])))
  end

  def update
    @development.update!(development_params)
  end

  def destroy
    @development.destroy!
    head :no_content
  end

  def resync
    @development.update_columns(sync_status: :pending) # rubocop:disable Rails/SkipsModelValidations
    @development.enqueue_sync
    render :show
  end

  # Suelta la ficha a todos los clientes de sus inboxes (deja el bot de flujos inactivo).
  def go_live
    Captain::Developments::GoLiveService.new(@development).go_live!
    render :show
  rescue Captain::Developments::GoLiveService::Error => e
    render json: { message: e.message }, status: :unprocessable_entity
  end

  # Regresa los inboxes de la ficha a su bot de flujos.
  def rollback
    Captain::Developments::GoLiveService.new(@development).rollback!
    render :show
  rescue Captain::Developments::GoLiveService::Error => e
    render json: { message: e.message }, status: :unprocessable_entity
  end

  # Bots de flujos de la cuenta que todavía no tienen ficha, para crear una nueva.
  def available_bots
    @agent_bots = account_flow_bots.where.not(id: account_developments.select(:agent_bot_id)).order(:name)
  end

  private

  def account_developments
    Current.account.captain_developments
  end

  def account_flow_bots
    Current.account.agent_bots.internal_flow
  end

  def set_development
    @development = account_developments.find(params[:id])
  end

  def development_params
    permitted = params.require(:development).permit(
      :assistant_id, :active, :notes, :development_key, :inbox_id, :team_questions_enabled, :team_question_timeout_minutes, :handoff_assignee_id,
      pilot_phone_numbers: [], agent_materials: [:label, :template_name],
      extra_details: [*Captain::Development::EXTRA_DETAIL_FIELDS.keys, { tipologias: Captain::Development::TIPOLOGIA_FIELDS }]
    )
    permitted[:assistant_id] = Current.account.captain_assistants.find(permitted[:assistant_id]).id if permitted[:assistant_id].present?
    permitted
  end
end
