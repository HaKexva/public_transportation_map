class CreateProblemReports < ActiveRecord::Migration[8.1]
  def change
    create_table :problem_reports do |t|
      t.string :category
      t.string :route_label
      t.string :route_id
      t.text :body
      t.string :page_url
      t.string :locale

      t.timestamps
    end
  end
end
