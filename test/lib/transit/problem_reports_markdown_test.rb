# frozen_string_literal: true

require "test_helper"

class ProblemReportsMarkdownTest < ActiveSupport::TestCase
  test "builds markdown with every report newest first" do
    older = ProblemReport.create!(
      category: "geometry", route_label: "紅22", route_id: "new_taipei_r22",
      body: "畫偏了", page_url: "http://www.example.com/bus", locale: "zh-TW"
    )
    newer = ProblemReport.create!(category: "depot", route_label: "593", body: "場站應為淡水站")

    markdown = Transit::ProblemReportsMarkdown.build(ProblemReport.newest_first.to_a)

    assert_includes markdown, "# 問題回報"
    assert_includes markdown, "## ##{newer.id}"
    assert_includes markdown, "## ##{older.id}"
    assert_equal markdown.index("## ##{newer.id}"), markdown.index("## ##{newer.id}")
    assert markdown.index("## ##{newer.id}") < markdown.index("## ##{older.id}")
    assert_includes markdown, "場站應為淡水站"
    assert_includes markdown, "畫偏了"
    assert_includes markdown, "紅22 (`new_taipei_r22`)"
    refute_includes markdown, "http://www.example.com/bus"
    refute_includes markdown, "來源頁面"
    refute_includes markdown, "語系"
    assert_includes markdown, "docs/problem_reports.md"
  end

  test "includes the hand-drawn route as GeoJSON" do
    path = { type: "LineString", coordinates: [ [ 121.5, 25.0 ], [ 121.51, 25.01 ] ] }.to_json
    report = ProblemReport.create!(category: "geometry", body: "應該走這裡", drawn_path: path)

    markdown = Transit::ProblemReportsMarkdown.build([ report ])

    assert_includes markdown, "手繪路線：1 筆、2 點"
    assert_includes markdown, "```geojson"
    assert_includes markdown, path
  end

  test "builds markdown for empty list" do
    markdown = Transit::ProblemReportsMarkdown.build([])
    assert_includes markdown, "還沒有人回報問題。"
  end

  test "export writes the file and includes admin response" do
    report = ProblemReport.create!(
      category: "ui", body: "按鈕沒反應", admin_response: "已 修復", status: "resolved"
    )
    Dir.mktmpdir do |dir|
      path = File.join(dir, "problem_reports.md")
      content = Transit::ProblemReportsMarkdown.export!(path: path)
      assert_equal content, File.read(path)
      assert_includes content, "## ##{report.id}"
      assert_includes content, "已 修復"
    end
  end
end
