class AddAdminResponseToProblemReports < ActiveRecord::Migration[8.1]
  def change
    add_column :problem_reports, :admin_response, :text
    add_column :problem_reports, :responded_at, :datetime
    add_column :problem_reports, :status, :string
  end
end
