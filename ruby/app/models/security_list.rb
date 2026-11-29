# frozen_string_literal: true

require 'tempfile'

class SecurityList < ApplicationRecord
  JPX_URL = 'https://www.jpx.co.jp/markets/statistics-equities/misc/01.html'
  COLUMNS = %w[日付 コード 銘柄名 市場・商品区分 33業種コード].freeze

  validates :file_title, uniqueness: true, presence: true
  validates :downloaded_at, presence: true

  class << self
    def sync!
      agent = Mechanize.new
      table = agent.get(JPX_URL).at('.component-file')
      title = table.at('th').text.strip
      url = URI.join(JPX_URL, table.at('a')['href'])
      extension = File.extname(url.path).downcase
      Tempfile.create(['jpx', extension]) do |file|
        agent.download(url.to_s, file.path)
        import!(title, rows_from(file.path, extension))
      end
    end

    def rows_from(path, extension)
      case extension
      when '.xlsx' then Roo::Excelx.new(path).sheet('Sheet1').to_a
      when '.xls' then Spreadsheet.open(path).worksheet('Sheet1').rows
      else raise ArgumentError, "Unsupported JPX file: #{extension}"
      end
    end

    def import!(title, rows)
      raise 'Unexpected JPX column layout' unless rows.first&.first(COLUMNS.size) == COLUMNS

      market_names = Market::INITIAL_DATA.pluck(:name)
      markets = Market.where(name: market_names).index_by(&:name)
      entries = rows.drop(1).filter_map do |row|
        next if row.empty?

        _, code, name, segment, industry = row
        market_name = market_names.find { |label| segment.to_s.start_with?(label) }
        next unless market_name

        code = code.is_a?(Numeric) ? code.to_i.to_s : code.to_s
        raise "Invalid JPX row: #{row.inspect}" unless code.match?(/\A[0-9A-Z]{4,5}\z/) && name.present?

        { code: code, name: name, market_id: markets.fetch(market_name).id, industry_code: Integer(industry) }
      end
      raise 'Empty JPX stock list' if entries.empty?
      raise 'Duplicate JPX code' unless entries.pluck(:code).uniq.size == entries.size

      transaction do
        connection.execute('LOCK TABLE securities IN SHARE ROW EXCLUSIVE MODE')
        securities = Security.all.index_by(&:code)
        conflicts = []
        entries.each do |attributes|
          security = securities[attributes[:code]] || Security.new
          security.assign_attributes(attributes)
          next unless security.changed?
          next if security.save

          # Historical listings can share a name with a new code.
          raise ActiveRecord::RecordInvalid, security unless security.errors.details == { name: [{ error: :taken, value: security.name }] }

          conflicts << security.code
        end
        if conflicts.empty?
          find_or_create_by!(file_title: title) { |record| record.downloaded_at = Date.current }
        else
          Rails.logger.warn("JPX name conflicts deferred: #{conflicts.join(', ')}")
        end
        conflicts
      end
    end
  end
end
