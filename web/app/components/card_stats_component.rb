# A card's numbers as a grid of labelled figures (CardStats).
class CardStatsComponent < ApplicationComponent
  # group_of: the card is shot in runs of that many: "Groups of 5" lists each run's
  # size in place of one group over the whole card.
  # compact: the range screen's right column (2026-12-02, the shooter: "compress more
  # information") - a small heading and five figures to a row, so all ten fit in
  # two short rows under the camera.
  def initialize(stats:, title: "This card", group_of: nil, compact: false)
    @stats, @title, @group_of, @compact = stats, title, group_of, compact
  end

  def call
    return compact_card if @compact

    render(CardComponent.new(title: @title)) do
      tag.dl(class: "grid grid-cols-2 gap-x-4 gap-y-3 sm:grid-cols-3") do
        safe_join(figures.map { |label, value| figure(label, value) })
      end
    end
  end

  private
    def figures
      s = @stats
      [
        [ "Total", s.any? ? s.score : "–" ],
        [ "Shots", s.count ],
        [ "Average", s.score_average || "–" ],
        [ "Inner tens", s.inner_tens ],
        group_figure,
        [ "Group center", s.count >= 2 ? "#{s.mean_point_offset_mm} mm #{s.mean_point_direction}" : "–" ],
        [ "Mean radius", s.mean_radius_mm ? "#{s.mean_radius_mm} mm" : "–" ],
        [ "Time per shot", s.average_interval_s ? "#{s.average_interval_s} s" : "–" ],
        [ "Found", s.found_by_text || "–" ],
        [ "Sound to score", s.median_detect_s ? "#{s.median_detect_s} s" : "–" ]
      ]
    end

    def group_figure
      return [ "Group", @stats.group_size_mm ? "#{@stats.group_size_mm} mm" : "–" ] unless @group_of

      sizes = @stats.group_sizes(of: @group_of)
      [ "Groups of #{@group_of}", sizes.any? ? "#{sizes.join(' · ')} mm" : "–" ]
    end

    def figure(label, value, compact: false)
      tag.div(class: ("min-w-0" if compact)) do
        safe_join([
          tag.dt(label, class: compact ? "truncate text-xs text-gray-600 dark:text-gray-300" : "text-sm text-gray-600 dark:text-gray-300"),
          tag.dd(value.to_s, class: compact ? "text-sm font-semibold leading-snug tabular-nums" : "text-lg font-semibold tabular-nums")
        ])
      end
    end

    def compact_card
      render(CardComponent.new(padding: :none, class: "px-4 py-3", "aria-label": @title)) do
        safe_join([
          tag.h2(@title, class: "mb-1.5 text-xs font-semibold uppercase tracking-wide text-gray-600 dark:text-gray-300"),
          tag.dl(class: "grid grid-cols-5 gap-x-3 gap-y-2") do
            safe_join(figures.map { |label, value| figure(label, value, compact: true) })
          end
        ])
      end
    end
end
