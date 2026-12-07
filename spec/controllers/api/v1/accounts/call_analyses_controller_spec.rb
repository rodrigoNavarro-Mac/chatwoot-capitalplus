require 'rails_helper'

RSpec.describe 'Call Analyses API', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent_role) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:call) { create(:call, account: account, conversation: conversation, accepted_by_agent: agent, provider: :aircall, status: 'completed') }

  describe 'GET /api/v1/accounts/{account.id}/call_analyses' do
    it 'returns unauthorized for agents' do
      get "/api/v1/accounts/#{account.id}/call_analyses", headers: agent_role.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns failed/low-confidence analyses to administrators' do
      failed = create(:call_analysis, call: call, agent: agent, status: 'failed', error_step: 'model_error')

      get "/api/v1/accounts/#{account.id}/call_analyses", headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      body = JSON.parse(response.body, symbolize_names: true)
      expect(body.pluck(:id)).to eq([failed.id])
    end
  end

  describe 'GET /api/v1/accounts/{account.id}/call_analyses/recent' do
    it 'returns the most recently analyzed completed calls (paginated), including the agent name' do
      analysis = create(:call_analysis, call: call, agent: agent, confidence: 'high')

      get "/api/v1/accounts/#{account.id}/call_analyses/recent", headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      body = JSON.parse(response.body, symbolize_names: true)
      expect(body[:payload].first[:id]).to eq(analysis.id)
      expect(body[:payload].first[:agent_name]).to eq(agent.available_name)
      expect(body[:meta]).to eq(current_page: 1, total_pages: 1, total_count: 1)
    end

    it 'filters by confidence and conversation_type' do
      create(:call_analysis, call: call, agent: agent, confidence: 'high', conversation_type: 'prospeccion_inicial')
      other_call = create(:call, account: account, conversation: conversation, accepted_by_agent: agent, provider: :aircall, status: 'completed')
      create(:call_analysis, call: other_call, agent: agent, confidence: 'low', conversation_type: 'seguimiento_pre_cita')

      get "/api/v1/accounts/#{account.id}/call_analyses/recent", params: { confidence: 'high' },
                                                                 headers: administrator.create_new_auth_token, as: :json

      body = JSON.parse(response.body, symbolize_names: true)
      expect(body[:payload].size).to eq(1)
      expect(body[:payload].first[:confidence]).to eq('high')
    end

    it 'paginates results' do
      30.times do
        other_call = create(:call, account: account, conversation: conversation, accepted_by_agent: agent, provider: :aircall, status: 'completed')
        create(:call_analysis, call: other_call, agent: agent)
      end

      get "/api/v1/accounts/#{account.id}/call_analyses/recent", params: { page: 2 },
                                                                 headers: administrator.create_new_auth_token, as: :json

      body = JSON.parse(response.body, symbolize_names: true)
      expect(body[:meta]).to eq(current_page: 2, total_pages: 2, total_count: 30)
      expect(body[:payload].size).to eq(5)
    end
  end

  describe 'GET /api/v1/accounts/{account.id}/call_analyses/:id' do
    it 'returns the full analysis detail, including qualification map and the underlying call' do
      analysis = create(:call_analysis, call: call, agent: agent,
                                        qualification_map: { 'presupuesto' => { 'captured' => true, 'evidence' => 'cita' } },
                                        objections: [{ 'category' => 'financiera', 'quote' => 'está caro' }])

      get "/api/v1/accounts/#{account.id}/call_analyses/#{analysis.id}", headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      body = JSON.parse(response.body, symbolize_names: true)
      expect(body[:id]).to eq(analysis.id)
      expect(body[:qualification_map]).to eq(presupuesto: { captured: true, evidence: 'cita' })
      expect(body[:objections]).to eq([{ category: 'financiera', quote: 'está caro' }])
      expect(body[:call][:id]).to eq(call.id)
    end

    it 'returns unauthorized for agents' do
      analysis = create(:call_analysis, call: call, agent: agent)

      get "/api/v1/accounts/#{account.id}/call_analyses/#{analysis.id}", headers: agent_role.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/call_analyses/:id/retry' do
    it 'enqueues AnalyzeJob for the same call_id' do
      analysis = create(:call_analysis, call: call, agent: agent, status: 'failed', error_step: 'model_error')

      expect { post "/api/v1/accounts/#{account.id}/call_analyses/#{analysis.id}/retry", headers: administrator.create_new_auth_token, as: :json }
        .to have_enqueued_job(CallAnalysis::AnalyzeJob).with(call.id)

      expect(response).to have_http_status(:success)
    end
  end

  describe 'PUT /api/v1/accounts/{account.id}/call_analyses/:id/review' do
    let(:analysis) { create(:call_analysis, call: call, agent: agent) }
    let(:path) { "/api/v1/accounts/#{account.id}/call_analyses/#{analysis.id}/review" }

    it 'stores the human review (blank stage = not applicable) and returns it' do
      put path, headers: administrator.create_new_auth_token, as: :json,
                params: { review: { outcome_type: 'cita', role: '', notes: 'agendó el sábado',
                                    stage_scores: { abre: '80', califica: '', inventada: '10' } } }

      expect(response).to have_http_status(:success)
      review = analysis.reload.review
      expect(review).to have_attributes(outcome_type: 'cita', role: nil, reviewer_id: administrator.id)
      expect(review.stage_scores).to eq('abre' => 80, 'califica' => nil)
    end

    it 'updates the same review on a second save' do
      2.times { put path, headers: administrator.create_new_auth_token, as: :json, params: { review: { outcome_type: 'cita' } } }

      expect(CallAnalysisReview.where(call_analysis: analysis).count).to eq(1)
    end

    it 'is not available to agents' do
      put path, headers: agent_role.create_new_auth_token, as: :json, params: { review: { outcome_type: 'cita' } }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'GET /api/v1/accounts/{account.id}/call_analyses/calibration' do
    it 'returns the agreement report' do
      get "/api/v1/accounts/#{account.id}/call_analyses/calibration", headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['reviewed_count']).to eq(0)
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/call_analyses/coaching' do
    it 'returns the coaching summary for an agent' do
      service = instance_double(CallAnalysis::AgentCoachingService, perform: { agent_id: agent.id, error: 'not_enough_calls' })
      allow(CallAnalysis::AgentCoachingService).to receive(:new).and_return(service)

      post "/api/v1/accounts/#{account.id}/call_analyses/coaching", headers: administrator.create_new_auth_token, as: :json,
                                                                    params: { agent_id: agent.id }

      expect(response).to have_http_status(:success)
      expect(response.parsed_body['error']).to eq('not_enough_calls')
    end
  end

  describe 'GET contactability and calibration_queue' do
    it 'returns contactability by hour and weekday' do
      get "/api/v1/accounts/#{account.id}/call_analyses/contactability", headers: administrator.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body).to include('timezone' => 'America/Mexico_City', 'by_hour' => [], 'by_weekday' => [])
    end

    it 'returns the suggested calibration queue' do
      analysis = create(:call_analysis, call: call, agent: agent, conversation_status: 'real', outcome_type: 'cita')

      get "/api/v1/accounts/#{account.id}/call_analyses/calibration_queue", headers: administrator.create_new_auth_token, as: :json

      expect(response.parsed_body.pluck('call_analysis_id')).to eq([analysis.id])
    end
  end
end
