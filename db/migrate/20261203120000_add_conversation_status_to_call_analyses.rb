class AddConversationStatusToCallAnalyses < ActiveRecord::Migration[7.1]
  def change
    add_column :call_analyses, :conversation_status, :string
  end
end
