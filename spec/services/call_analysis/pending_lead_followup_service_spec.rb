require 'rails_helper'

describe CallAnalysis::PendingLeadFollowupService do
  let(:tz) { 'America/Mexico_City' }
  # martes 10:00 CDMX
  let(:now) { Time.find_zone(tz).local(2026, 12, 8, 10, 0) }
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, name: 'Eunice Vazquez') }
  let(:tasks_client) { instance_double(Crm::Zoho::Api::TasksClient, create: {}) }
  let(:finder) { instance_double(Crm::Zoho::ContactFinderService, find_or_create: { zoho_id: 'Z1', zoho_module: 'Leads' }) }

  def new_lead(arrived_at, name: 'Juan Pérez')
    contact = create(:contact, account: account, name: name, phone_number: "+52155#{rand(10_000_000..99_999_999)}")
    conversation = create(:conversation, account: account, contact: contact, assignee: agent)
    create(:message, :bot_message, account: account, conversation: conversation, created_at: arrived_at,
                                   additional_attributes: { 'template_params' => { 'name' => 'bienvenida' } })
    conversation
  end

  def run(at = now)
    travel_to(at) { described_class.new(account: account, now: at).perform }
  end

  before do
    account.enable_features!('crm_integration')
    create(:integrations_hook, :zoho_crm, account: account, status: 'enabled')
    allow(Crm::Zoho::Api::TasksClient).to receive(:new).and_return(tasks_client)
    allow(Crm::Zoho::ContactFinderService).to receive(:new).and_return(finder)
  end

  it 'creates one Zoho task, due today, for a lead that arrived overnight and was never called' do
    conversation = new_lead(now.change(hour: 1))

    2.times { run }

    expect(tasks_client).to have_received(:create).once.with(
      hash_including(zoho_id: 'Z1', zoho_module: 'Leads', details: hash_including(due_date: now.to_date, owner_email: agent.email))
    )
    expect(conversation.reload.additional_attributes.dig('lead_call_followup', 'zoho_task_at')).to be_present
    expect(conversation.messages.where(private: true)).to be_empty
  end

  it 'does nothing for a lead that already got a call' do
    conversation = new_lead(now.change(hour: 1))
    create(:call, conversation: conversation, provider: :aircall, direction: :outgoing, created_at: now.change(hour: 9))

    run

    expect(tasks_client).not_to have_received(:create)
  end

  it 'waits for the 24 h net for a lead that arrived during office hours' do
    new_lead(now - 30.minutes)

    run

    expect(tasks_client).not_to have_received(:create)
  end

  it 'leaves one private note mentioning the assignee once the lead is 24 h without calls' do
    conversation = new_lead(now - 25.hours)

    2.times { run }

    notes = conversation.messages.where(private: true)
    expect(notes.count).to eq(1)
    expect(notes.first.content).to include("mention://user/#{agent.id}/").and include('25 h sin ninguna llamada')
    expect(tasks_client).to have_received(:create).once
  end

  it 'ignores conversations whose first message is not the Zoho template (reactivations)' do
    conversation = create(:conversation, account: account, assignee: agent)
    create(:message, account: account, conversation: conversation, created_at: now - 10.days)
    create(:message, :bot_message, account: account, conversation: conversation, created_at: now - 26.hours,
                                   additional_attributes: { 'template_params' => { 'name' => 'reactivacion' } })

    run

    expect(tasks_client).not_to have_received(:create)
    expect(conversation.messages.where(private: true)).to be_empty
  end

  it 'does not run on Sundays' do
    sunday = Time.find_zone(tz).local(2026, 12, 6, 10, 0)
    new_lead(sunday - 30.hours)

    run(sunday)

    expect(tasks_client).not_to have_received(:create)
  end

  it 'does not run outside office hours' do
    new_lead(now - 30.hours)

    run(now.change(hour: 20))

    expect(tasks_client).not_to have_received(:create)
  end
end
