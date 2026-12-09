require 'rails_helper'

RSpec.describe 'Api::V1::Accounts::Captain::Developments', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:agent_bot) do
    create(:agent_bot, :internal_flow, account: account, bot_config: { 'variables' => { 'desarrollo' => 'Amura', 'ciudad' => 'Mérida' } })
  end
  let(:base_url) { "/api/v1/accounts/#{account.id}/captain/developments" }

  def json_response
    JSON.parse(response.body, symbolize_names: true)
  end

  describe 'GET index' do
    it 'lets agents read the sheets with bot variables and preview' do
      create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant)

      get base_url, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      sheet = json_response[:payload].first
      expect(sheet[:name]).to eq('Amura')
      expect(sheet[:bot_variables]).to eq({ ciudad: 'Mérida' })
      expect(sheet[:assistant_name]).to eq(assistant.name)
      expect(sheet[:knowledge_preview]).to include('# Desarrollo Amura')
    end
  end

  describe 'GET available_bots' do
    it 'lists flow bots without a sheet' do
      create(:captain_development, account: account, agent_bot: agent_bot)
      free_bot = create(:agent_bot, :internal_flow, account: account, name: 'Bot 777')
      create(:agent_bot, account: account, name: 'Webhook bot')

      get "#{base_url}/available_bots", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(json_response[:payload].pluck(:id)).to eq([free_bot.id])
    end
  end

  describe 'POST create' do
    it 'creates a sheet for a flow bot' do
      post base_url, headers: admin.create_new_auth_token, as: :json,
                     params: { development: { agent_bot_id: agent_bot.id, assistant_id: assistant.id } }

      expect(response).to have_http_status(:success)
      expect(account.captain_developments.last).to have_attributes(agent_bot_id: agent_bot.id, assistant_id: assistant.id)
    end

    it 'is forbidden for agents' do
      post base_url, headers: agent.create_new_auth_token, as: :json, params: { development: { agent_bot_id: agent_bot.id } }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'does not accept a bot from another account' do
      other_bot = create(:agent_bot, :internal_flow)

      post base_url, headers: admin.create_new_auth_token, as: :json, params: { development: { agent_bot_id: other_bot.id } }

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH update' do
    let!(:development) { create(:captain_development, account: account, agent_bot: agent_bot) }

    it 'updates extra details, tipologías and notes' do
      patch "#{base_url}/#{development.id}", headers: admin.create_new_auth_token, as: :json,
                                             params: { development: {
                                               notes: 'Aceptamos Infonavit',
                                               extra_details: { enganche: '10%', tipologias: [{ nombre: 'Lote A', m2: '249' }] }
                                             } }

      expect(response).to have_http_status(:success)
      expect(development.reload.extra_details).to eq('enganche' => '10%', 'tipologias' => [{ 'nombre' => 'Lote A', 'm2' => '249' }])
      expect(json_response[:knowledge_preview]).to include('Aceptamos Infonavit')
    end

    it 'rejects an assistant from another account' do
      patch "#{base_url}/#{development.id}", headers: admin.create_new_auth_token, as: :json,
                                             params: { development: { assistant_id: create(:captain_assistant).id } }

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST resync and DELETE destroy' do
    let!(:development) { create(:captain_development, account: account, agent_bot: agent_bot) }

    it 'enqueues a sync' do
      expect do
        post "#{base_url}/#{development.id}/resync", headers: admin.create_new_auth_token, as: :json
      end.to have_enqueued_job(Captain::Developments::SyncJob)
      expect(response).to have_http_status(:success)
    end

    it 'deletes the sheet but keeps the bot' do
      delete "#{base_url}/#{development.id}", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Captain::Development.exists?(development.id)).to be(false)
      expect(AgentBot.exists?(agent_bot.id)).to be(true)
    end
  end

  describe 'POST go_live and rollback' do
    let(:inbox) { create(:inbox, account: account) }
    let!(:bot_inbox) { create(:agent_bot_inbox, agent_bot: agent_bot, inbox: inbox) }
    let(:development) { create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant) }

    it 'releases the inboxes to the assistant and keeps the flow bot inactive' do
      post "#{base_url}/#{development.id}/go_live", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(json_response).to include(live: true, inbox_names: [inbox.name])
      expect(bot_inbox.reload).to be_inactive
      expect(CaptainInbox.find_by(inbox: inbox).captain_assistant).to eq(assistant)
      expect(inbox.reload.development_key).to eq('Amura')
    end

    it 'returns the inboxes to the flow bot' do
      Captain::Developments::GoLiveService.new(development).go_live!

      post "#{base_url}/#{development.id}/rollback", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(json_response[:live]).to be(false)
      expect(bot_inbox.reload).to be_active
      expect(CaptainInbox.exists?(inbox: inbox)).to be(false)
    end

    it 'relinks the flow bot when going back after it was removed from the inbox' do
      Captain::Developments::GoLiveService.new(development).go_live!
      bot_inbox.destroy!

      post "#{base_url}/#{development.id}/rollback", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(inbox.reload.agent_bot_inbox).to have_attributes(agent_bot_id: agent_bot.id, status: 'active')
      expect(CaptainInbox.exists?(inbox: inbox)).to be(false)
    end

    it 'reports a sheet released when only the sheet links the inbox' do
      Captain::Developments::GoLiveService.new(development).go_live!
      bot_inbox.destroy!

      get "#{base_url}/#{development.id}", headers: agent.create_new_auth_token, as: :json

      expect(json_response).to include(live: true, inbox_id: inbox.id, development_key: 'Amura')
    end

    it 'refuses to release a sheet without assistant' do
      development.update!(assistant: nil)

      post "#{base_url}/#{development.id}/go_live", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_response[:message]).to include('asistente')
      expect(bot_inbox.reload).to be_active
    end

    it 'does not let agents release a sheet' do
      post "#{base_url}/#{development.id}/go_live", headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(bot_inbox.reload).to be_active
    end
  end
end
