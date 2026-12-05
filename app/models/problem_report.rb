# frozen_string_literal: true

class ProblemReport < ApplicationRecord
  CATEGORIES = %w[geometry termini depot schedule ui other].freeze
  STATUSES = %w[open resolved].freeze

  validates :body, presence: true, length: { maximum: 4000 }
  validates :category, inclusion: { in: CATEGORIES }, allow_blank: true
  validates :route_label, length: { maximum: 200 }, allow_blank: true
  validates :route_id, length: { maximum: 120 }, allow_blank: true
  validates :page_url, length: { maximum: 2000 }, allow_blank: true
  validates :admin_response, length: { maximum: 4000 }, allow_blank: true
  validates :status, inclusion: { in: STATUSES }
  validate :drawn_path_must_be_valid_geometry

  MAX_DRAWN_POINTS = 2000
  MAX_DRAWN_PATH_BYTES = 80_000
  DRAWN_GEOMETRY_TYPES = %w[LineString MultiLineString].freeze

  before_validation :normalize_status
  before_validation :normalize_drawn_path
  before_save :touch_responded_at, if: :admin_response_changed?

  after_create_commit :export_problem_reports_markdown
  after_update_commit :export_problem_reports_markdown

  scope :newest_first, -> { order(created_at: :desc) }
  scope :open_first, -> { order(Arel.sql("CASE WHEN status = 'open' THEN 0 ELSE 1 END"), created_at: :desc) }

  def open?
    status == "open"
  end

  def resolved?
    status == "resolved"
  end

  # Parsed GeoJSON geometry the user drew on the map (nil when none/invalid).
  def drawn_geometry
    return nil if drawn_path.blank?

    geometry = JSON.parse(drawn_path)
    geometry.is_a?(Hash) ? geometry : nil
  rescue JSON::ParserError
    nil
  end

  # Array of strokes, each an array of [lng, lat].
  def drawn_strokes
    geometry = drawn_geometry
    return [] unless geometry

    case geometry["type"]
    when "LineString" then [ geometry["coordinates"] ]
    when "MultiLineString" then geometry["coordinates"]
    else []
    end
  end

  def drawn_point_count
    drawn_strokes.sum(&:size)
  end

  private

  def normalize_drawn_path
    self.drawn_path = nil if drawn_path.blank?
  end

  def drawn_path_must_be_valid_geometry
    return if drawn_path.blank?

    if drawn_path.bytesize > MAX_DRAWN_PATH_BYTES
      errors.add(:drawn_path, "is too large")
      return
    end

    geometry = drawn_geometry
    unless geometry && DRAWN_GEOMETRY_TYPES.include?(geometry["type"])
      errors.add(:drawn_path, "is not a valid line geometry")
      return
    end

    strokes = drawn_strokes
    valid = strokes.is_a?(Array) && strokes.all? do |stroke|
      stroke.is_a?(Array) && stroke.size >= 2 && stroke.all? do |pt|
        pt.is_a?(Array) && pt.size >= 2 &&
          pt[0].is_a?(Numeric) && pt[1].is_a?(Numeric) &&
          pt[0].between?(-180, 180) && pt[1].between?(-90, 90)
      end
    end

    if !valid
      errors.add(:drawn_path, "has invalid coordinates")
    elsif drawn_point_count > MAX_DRAWN_POINTS
      errors.add(:drawn_path, "has too many points")
    end
  end

  def export_problem_reports_markdown
    Transit::ProblemReportsMarkdown.auto_export!
  end

  def normalize_status
    self.status = "open" if status.blank?
  end

  def touch_responded_at
    self.responded_at = Time.current if admin_response.present?
  end
end
