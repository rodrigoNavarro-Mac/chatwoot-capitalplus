require 'rails_helper'

RSpec.describe 'Webhooks::CliqController', type: :request do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:team_question) { create(:captain_team_question, assistant: assistant, conversation: conversation) }
  let(:headers) { { 'X-Chatwoot-Secret' => CaptainCliqHelpers::CLIQ_SECRET } }

  before do
    configure_captain_cliq!
    conversation.update!(status: :open)
    allow_any_instance_of(Captain::AssistantResponse).to receive(:update_response_embedding) # rubocop:disable RSpec/AnyInstance
  end

  def post_answer(reference: team_question.reference, answer: 'Sí, hasta 24 meses.', headers: self.headers)
    post '/webhooks/cliq/team_answers', params: { reference: reference, answer: answer, answered_by: 'Mauricio' },
                                        headers: headers, as: :json
  end

  it 'rejects a wrong secret' do
    post_answer(headers: { 'X-Chatwoot-Secret' => 'otro' })

    expect(response).to have_http_status(:unauthorized)
    expect(team_question.reload).to be_pending
  end

  it 'returns not found for an unknown reference' do
    post_answer(reference: 'Q-noexiste')

    expect(response).to have_http_status(:not_found)
  end

  it 'saves the answer and returns the message for Cliq' do
    post_answer

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['message']).to include('FAQ')
    expect(team_question.reload).to be_answered
  end

  it 'accepts the reference without the Q- prefix and answers conflict the second time' do
    post_answer(reference: team_question.token)
    post_answer

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body['message']).to include('Mauricio')
  end
end
