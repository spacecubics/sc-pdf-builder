# frozen_string_literal: true

require 'asciidoctor-pdf'

module SpaceCubics
  module TableSplitRowspan
    module Converter
      def convert_table(node)
        previous = @split_rowspan
        @split_rowspan = node.role? 'split-rowspan'
        extend TableInterface if @split_rowspan && !is_a?(TableInterface)
        super
      ensure
        @split_rowspan = previous
      end
    end

    module TableInterface
      def table(data, options = {}, &block)
        return super unless @split_rowspan

        result = make_table(data, options, &block)
        result.extend(Pagination)
        result.draw
        result
      end
    end

    # Hooks for prawn-table 0.2.2. Keep its header, positioning and page
    # handling, but decide breaks from the resolved heights of individual rows.
    module Pagination
      def draw
        # Prawn inserts placeholders immediately after their master. Queue
        # complete rows so a break cannot separate cells on the same line.
        cells.sort_by! { |cell| [cell.row, cell.column] }
        @edges = [0.0]
        row_heights.each { |height| @edges << @edges.last + height }
        @spans = Hash.new { |hash, row| hash[row] = [] }
        @labels = {}
        cells.each do |cell|
          next if cell.row < number_of_header_rows || cell.rowspan == 1

          finish = cell.row + cell.rowspan
          minimum = cell.natural_content_height + cell.padding_top + cell.padding_bottom
          (cell.row...finish).each do |row|
            @labels[[row, cell.column]] = cell
            @spans[row] << [cell.row, finish, minimum] unless row == cell.row
          end
        end
        @page_start = number_of_header_rows
        @split_row = nil
        # Work backwards so each break leaves a valid layout on full pages.
        page_height = @pdf.reference_bounds.height - @edges[@page_start]
        @breaks = Array.new(@edges.size)
        @breaks[-1] = @edges.size - 1
        (@edges.size - 2).downto(@page_start) do |first|
          @breaks[first] = find_split_row(first, page_height)
        end
        super
      end

      private

      # A partial first page may fit a data row but not its wrapped label.
      def initial_row_on_initial_page
        result = super
        return result unless result == -1

        available = @pdf.y - @pdf.reference_bounds.absolute_bottom - @edges[@page_start]
        @split_row = find_split_row(@page_start, available)
        return result if @split_row

        @pdf.bounds.move_past_bottom
        0
      end

      def start_new_page?(cell, offset, bounds)
        return false unless cell.column.zero? && cell.row >= @page_start

        available = offset - @edges[@page_start] - bounds.absolute_bottom
        @split_row ||= find_split_row(@page_start, available)
        raise Prawn::Errors::CannotFit, "Cannot fit table starting at row #{@page_start + 1}" unless @split_row

        return false unless cell.row == @split_row

        @page_start = cell.row
        @split_row = nil
        true
      end

      def find_split_row(first, available)
        limit = @edges[first] + available + Prawn::FLOAT_PRECISION
        last = (@edges.bsearch_index { |edge| edge > limit } || @edges.size) - 1
        last.downto(first + 1) do |candidate|
          next unless @breaks[candidate]

          # Check both continuing labels and labels newly split on this page.
          next unless @spans[first].all? do |_, finish, minimum|
            @edges[[candidate, finish].min] - @edges[first] + Prawn::FLOAT_PRECISION >= minimum
          end

          return candidate if @spans[candidate].all? do |start, _, minimum|
            @edges[candidate] - @edges[[first, start].max] + Prawn::FLOAT_PRECISION >= minimum
          end
        end
        nil
      end

      # Prawn queues the master cell and one placeholder per covered slot.
      # Replace the first visible slot with a page-local copy of the master.
      def ink_and_draw_cells(entries, draw_cells = true)
        body = entries.drop(number_of_header_rows * column_length)
        repeat_split_rowspan_labels(body) if draw_cells && !body.empty?
        super
      end

      def repeat_split_rowspan_labels(body)
        first = body.first.first.row
        finish = body.last.first.row + 1
        body.each do |entry|
          cell = entry.first
          label = @labels[[cell.row, cell.column]]
          next unless label && cell.row == [first, label.row].max

          next if label.row >= first && label.row + label.rowspan <= finish

          # clone retains the singleton accessors installed by Prawn.
          fragment = label.clone
          fragment.row = cell.row
          fragment.instance_variable_set(:@dummy_cells, [])
          fragment.width = label.width
          fragment.height = @edges[[finish, label.row + label.rowspan].min] - @edges[cell.row]
          entry[0] = fragment
        end
      end
    end
  end
end

Asciidoctor::PDF::Converter.prepend SpaceCubics::TableSplitRowspan::Converter
