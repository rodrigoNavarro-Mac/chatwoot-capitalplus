require 'rails_helper'

RSpec.describe Captain::TeamQuestions::AnswerService do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:team_question) { create(:captain_team_question, assistant: assistant, conversation: conversation) }

  before do
    create(:message, conversation: conversation, message_type: :incoming, account: account, inbox: inbox)
    allow_any_instance_of(Captain::AssistantResponse).to receive(:update_response_embedding) # rubocop:disable RSpec/AnyInstance
  end

  def answer(text = 'Sí, hasta 24 meses con 30% de enganche.', by: 'Mauricio')
    described_class.new(team_question, answer: text, answered_by: by).perform
  end

  context 'when the assistant is still handling the conversation' do
    before { conversation.update_columns(status: Conversation.statuses[:pending]) } # rubocop:disable Rails/SkipsModelValidations

    it 'sends the answer to the customer and saves it as an approved FAQ' do
      result = answer

      expect(result).to be_ok
      expect(result.message).to include('Enviada al cliente')
      message = conversation.messages.where(private: false).outgoing.last
      expect(message.content).to include('hasta 24 meses')
      expect(message.sender).to eq(assistant)
      faq = assistant.responses.last
      expect(faq).to have_attributes(question: '¿Aceptan pagos a 24 meses?', answer: 'Sí, hasta 24 meses con 30% de enganche.')
      expect(team_question.reload).to have_attributes(status: 'answered', delivery: 'to_customer', answered_by: 'Mauricio',
                                                      assistant_response_id: faq.id)
    end
  end

  it 'saves the FAQ with the question corrected by the team' do
    described_class.new(team_question, answer: 'No, solo transferencia.', answered_by: 'Mauricio',
                                       question: '  ¿Aceptan pago 100% en   efectivo? ').perform

    expect(assistant.responses.last.question).to eq('¿Aceptan pago 100% en efectivo?')
    expect(team_question.reload.question).to eq('¿Aceptan pago 100% en efectivo?')
  end

  it 'leaves a private note when an advisor already has the conversation' do
    conversation.update!(status: :open)

    result = answer

    expect(result.message).to include('nota')
    expect(conversation.messages.where(private: true).last.content).to include('El equipo respondió', 'hasta 24 meses')
    expect(conversation.messages.where(private: false).outgoing).to be_empty
    expect(team_question.reload.delivery).to eq('as_note')
  end

  it 'accepts a late answer for an expired question' do
    team_question.update!(status: :expired)

    expect(answer).to be_ok
    expect(team_question.reload.status).to eq('answered')
  end

  it 'refuses a second answer and says who answered' do
    answer
    result = answer('Otra respuesta', by: 'Eunice')

    expect(result.status).to eq(:already_answered)
    expect(result.message).to include('Mauricio')
    expect(assistant.responses.count).to eq(1)
  end

  it 'rejects an empty answer' do
    expect(answer('   ').status).to eq(:invalid)
    expect(team_question.reload).to be_pending
  end
end
