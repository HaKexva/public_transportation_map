# frozen_string_literal: true

namespace :problem_reports do
  desc "Export all problem reports to docs/problem_reports.md"
  task export: :environment do
    content = Transit::ProblemReportsMarkdown.export!
    puts "Wrote #{Transit::ProblemReportsMarkdown.file_path} (#{content.bytesize} bytes)"
  end
end
