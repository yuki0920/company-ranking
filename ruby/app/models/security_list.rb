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
        import!(title, rows_from(file.path, extension), JpxDelistings.fetch(agent))
      end
    end

    def rows_from(path, extension)
      case extension
      when '.xlsx' then Roo::Excelx.new(path).sheet('Sheet1').to_a
      when '.xls' then Spreadsheet.open(path).worksheet('Sheet1').rows
      else raise ArgumentError, "Unsupported JPX file: #{extension}"
      end
    end

    def import!(title, rows, delistings)
      raise 'Unexpected JPX column layout' unless rows.first&.first(COLUMNS.size) == COLUMNS

      data = rows.drop(1).reject { |row| row.compact.empty? }
      dates = data.map { |row| row.first.to_i }.uniq
      raise 'Missing or inconsistent JPX stock list dates' unless dates.one?

      as_of = Date.strptime(dates.first.to_s, '%Y%m%d')
      raise 'JPX stock list date is in the future' if as_of > Date.current

      market_names = Market::INITIAL_DATA.pluck(:name)
      markets = Market.where(name: market_names).index_by(&:name)
      listed_codes = Set.new
      entries = data.filter_map do |row|
        _, code, name, segment, industry = row
        code = code.is_a?(Numeric) ? code.to_i.to_s : code.to_s
        listed_codes << code
        market_name = market_names.find { |label| segment.to_s.start_with?(label) }
        next unless market_name

        raise "Invalid JPX row: #{row.inspect}" unless code.match?(/\A[0-9A-Z]{4,5}\z/) && name.present?

        { code: code, name: name, market_id: markets.fetch(market_name).id, industry_code: Integer(industry), last_listed_on: as_of, delisted_on: nil }
      end
      raise 'Empty JPX stock list' if entries.empty?
      raise 'Duplicate JPX code' unless entries.pluck(:code).uniq.size == entries.size

      transaction do
        connection.execute('LOCK TABLE securities IN SHARE ROW EXCLUSIVE MODE')
        raise 'Out-of-order JPX stock list' if Security.exists?(last_listed_on: (as_of + 1)..)

        securities = Security.all.index_by(&:code)
        entries.each do |attributes|
          security = securities[attributes[:code]] || Security.new
          security.assign_attributes(attributes)
          security.save! if security.changed?
        end
        delistings.each do |code, date|
          security = securities[code]
          next if security.nil? || listed_codes.include?(code) || date > as_of
          next if security.last_listed_on && date <= security.last_listed_on
          next if security.delisted_on == date

          security.update!(delisted_on: date)
        end
        find_or_create_by!(file_title: title) { |record| record.downloaded_at = Date.current }
      end
    end
  end
end
