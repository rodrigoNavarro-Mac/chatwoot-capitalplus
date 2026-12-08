json.id development.id
json.name development.name
json.agent_bot_id development.agent_bot_id
json.agent_bot_name development.agent_bot&.name
json.assistant_id development.assistant_id
json.assistant_name development.assistant&.name
json.document_id development.document_id
json.active development.active
json.bot_variables development.bot_variables
json.extra_details development.extra_details
json.notes development.notes
json.pilot_phone_numbers development.pilot_phone_numbers
go_live = Captain::Developments::GoLiveService.new(development)
json.live go_live.live?
json.inbox_names go_live.inboxes.map(&:name)
json.team_questions_enabled development.team_questions_enabled
json.team_question_timeout_minutes development.team_question_timeout_minutes
json.handoff_assignee_id development.handoff_assignee_id
json.handoff_assignee_name development.handoff_assignee&.name
json.cliq_configured Captain::Cliq::PostQuestionService.configured?
json.pending_team_questions_count development.team_questions.pending.count
json.sync_status development.sync_status
json.last_synced_at development.last_synced_at&.to_i
json.last_sync_error development.last_sync_error
json.faq_count development.document ? development.document.responses.size : 0
json.knowledge_preview development.to_knowledge_markdown
json.max_knowledge_length Captain::Development::MAX_KNOWLEDGE_LENGTH
json.updated_at development.updated_at.to_i
