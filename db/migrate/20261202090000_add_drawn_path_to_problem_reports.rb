# frozen_string_literal: true

class AddDrawnPathToProblemReports < ActiveRecord::Migration[8.1]
  def change
    add_column :problem_reports, :drawn_path, :text
  end
end
