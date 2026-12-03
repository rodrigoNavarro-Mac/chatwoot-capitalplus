class CreateCallAnalysisReviews < ActiveRecord::Migration[7.1]
  def change
    create_table :call_analysis_reviews do |t|
      t.bigint :account_id, null: false
      t.bigint :call_analysis_id, null: false
      t.bigint :reviewer_id
      t.string :role
      t.string :conversation_type
      t.string :outcome_type
      t.string :intent_level
      t.jsonb :stage_scores, default: {}, null: false
      t.text :notes
      t.timestamps
    end
    add_index :call_analysis_reviews, :call_analysis_id, unique: true
    add_index :call_analysis_reviews, [:account_id, :created_at]
  end
end
