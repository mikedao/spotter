# The Start step's "From your training plan" option: what the block asks of this session,
# a block of the plan on CompetitiveShooter.org (SitePlan::Block, `from_site`).
PlanChoice = Data.define(:name, :day_label, :instructions, :shots, :per_card, :group, :course, :tags, :counts_note) do
  def self.from_site(block)
    new(name: block.name, day_label: block.day_label,
        instructions: block.instructions, shots: block.shots, per_card: block.per_card, group: block.group, course: block.course,
        tags: [], counts_note: "Counts for your plan on CompetitiveShooter.org: the shots are sent there when you finish.")
  end

  # The cards the shots fill: [ 10, 10 ], or [ 10, 5 ] when the last is short.
  def cards
    return [] unless shots

    Array.new(shots / per_card, per_card) + [ shots % per_card ].reject(&:zero?)
  end
end
