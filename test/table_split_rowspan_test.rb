# frozen_string_literal: true

require_relative '../scripts/asciidoctor_extensions/table_split_rowspan'
require 'pdf/reader'
require 'stringio'

def render_table(source)
  pdf = Asciidoctor.convert(source, backend: 'pdf', standalone: true, to_file: false)
  PDF::Reader.new(StringIO.new(pdf.render)).pages.map(&:text)
end

ids = Array.new(120) { |index| format('PIN%03d', index) }
pages = render_table <<~ADOC
  [cols="1,5",options="header",role="split-rowspan"]
  |===
  |Group |Signal
  .120+|Bank703 Control Signals
  #{ids.map { |id| "|#{id}" }.join("\n")}
  |===
ADOC

raise 'expected at least three pages' unless pages.size >= 3
raise 'missing, reordered or duplicated rows' unless pages.join.scan(/PIN\d+/) == ids
pages.each do |page|
  raise 'missing header or group' unless %w[Group Signal Bank703 Control Signals].all? { |word| page.split.count(word) == 1 }
  raise 'orphaned header' unless page.include?('PIN')
end

small = <<~ADOC
  [cols="1,1"]
  |===
  .2+|Label |First
  |Second
  |===
ADOC
plain = render_table(small)
split = render_table(small.sub('1,1"', '1,1",role="split-rowspan"'))
raise 'short table changed' unless plain == split && split.join.scan('Label').size == 1

# Each label needs four 20pt rows, and each page holds at most five.
def draw_fixed_rows(count)
  pdf = Prawn::Document.new(page_size: [200, 100], margin: 0)
  label = { content: 'Group', rowspan: count, padding: [30, 0, 30, 0] }
  data = Array.new(count) { |i| [{ content: "Row#{i}", height: 20, padding: 0 }] }
  data.first.unshift(label)
  table = pdf.make_table(data, column_widths: [100, 100])
  table.extend(SpaceCubics::TableSplitRowspan::Pagination)
  table.draw
  PDF::Reader.new(StringIO.new(pdf.render)).pages.map(&:text)
end

pages = draw_fixed_rows(12)
counts = pages.map { |page| page.scan(/Row\d+/).size }
raise "unexpected page sizes #{counts}" unless counts == [4, 4, 4]
raise 'missing repeated label' unless pages.all? { |page| page.include?('Group') }

begin
  draw_fixed_rows(7)
  raise 'expected an error for an impossible split'
rescue Prawn::Errors::CannotFit
  # Neither page can hold fewer than four rows.
end

puts 'PASS table rowspan splitting and label repetition'
