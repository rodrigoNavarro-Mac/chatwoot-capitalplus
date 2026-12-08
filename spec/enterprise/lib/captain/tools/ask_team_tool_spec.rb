require 'rails_helper'

RSpec.describe Captain::Tools::AskTeamTool, type: :model do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:development) { create(:captain_development, account: account, assistant: assistant, team_questions_enabled: true) }
  let(:contact) { create(:contact, account: account, name: 'Ana', phone_number: '+5212228442014') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:tool) { described_class.new(assistant) }
  let(:tool_context) { Struct.new(:state).new({ conversation: { id: conversation.id } }) }

  before do
    create(:agent_bot_inbox, inbox: inbox, agent_bot: development.agent_bot)
    configure_captain_cliq!
    conversation.update_columns(status: Conversation.statuses[:pending]) # rubocop:disable Rails/SkipsModelValidations
  end

  context 'when Cliq accepts the post' do
    let!(:cliq) { stub_request(:post, CaptainCliqHelpers::CLIQ_POST_URL).to_return(status: 204) }

    it 'creates the question, posts it to Cliq, leaves a note and schedules the timeout' do
      result = nil
      expect { result = tool.perform(tool_context, question: '¿Aceptan pagos a 24 meses?') }
        .to change(Captain::TeamQuestion, :count).by(1)
        .and have_enqueued_job(Captain::TeamQuestions::TimeoutJob)

      team_question = Captain::TeamQuestion.last
      expect(team_question).to have_attributes(status: 'pending', development_id: development.id, conversation_id: conversation.id)
      expect(team_question.expires_at).to be_within(1.minute).of(4.hours.from_now)
      expect(cliq.with { |req| req.body.include?(team_question.reference) && req.body.include?('…2014') }).to have_been_made
      expect(conversation.messages.where(private: true).last.content).to include('Pregunté al equipo')
      expect(result).to include('Déjame confirmarlo con el área')
      expect(result).to include('Do NOT start with "Sí"')
    end

    it 'does not ask the same question twice while it is pending' do
      tool.perform(tool_context, question: '¿Aceptan pagos a 24 meses?')

      expect { tool.perform(tool_context, question: 'aceptan pagos a 24 meses') }.not_to change(Captain::TeamQuestion, :count)
      expect(tool.perform(tool_context, question: '¿Aceptan pagos a 24 meses?')).to include('still waiting')
    end

    it 'uses the timeout configured in the development' do
      development.update!(team_question_timeout_minutes: 30)
      tool.perform(tool_context, question: '¿Hay descuento de contado?')

      expect(Captain::TeamQuestion.last.expires_at).to be_within(1.minute).of(30.minutes.from_now)
    end
  end

  it 'marks the question failed and offers an advisor when Cliq rejects the post' do
    stub_request(:post, CaptainCliqHelpers::CLIQ_POST_URL).to_return(status: 500, body: 'error')

    result = tool.perform(tool_context, question: '¿Aceptan pagos a 24 meses?')

    expect(Captain::TeamQuestion.last).to have_attributes(status: 'failed')
    expect(result).to include('cannot be asked')
  end

  it 'does not ask when the development has team questions disabled' do
    development.update!(team_questions_enabled: false)

    expect { tool.perform(tool_context, question: '¿Aceptan pagos a 24 meses?') }.not_to change(Captain::TeamQuestion, :count)
  end

  it 'is offered to the assistant only when a development enables it and Cliq is configured' do
    development
    tool_names = -> { assistant.send(:agent_tools).map { |t| t.class.name.demodulize } }
    expect(tool_names.call).to include('AskTeamTool')

    InstallationConfig.find_by(name: 'CAPTAIN_CLIQ_POST_URL').update!(value: '')
    expect(tool_names.call).not_to include('AskTeamTool')
  end
end
