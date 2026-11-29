# frozen_string_literal: true

class JpxDelistings
  URL = 'https://www.jpx.co.jp/listing/stocks/delisted/index.html'

  def self.fetch(agent)
    page = agent.get(URL)
    archives = page.search('option[value*="/listing/stocks/delisted/archives-"]').pluck('value').uniq
    raise 'Missing JPX delisting archives' if archives.empty?

    dates = {}
    ([nil] + archives).each do |archive|
      source = archive ? agent.get(URI.join(URL, archive).to_s) : page
      table = source.search('table').find { |item| item.search('thead th').first(3).map { |cell| cell.text.strip } == %w[上場廃止日 銘柄名 コード] }
      raise 'Unexpected JPX delisting table' unless table

      table.search('tbody tr').each do |row|
        cells = row.search('td')
        code = cells[2]&.text.to_s.strip
        next unless code.match?(/\A[0-9A-Z]{4,5}\z/)

        date = Date.strptime(cells[0].text.strip, '%Y/%m/%d')
        next if date > Date.current

        dates[code] = [dates[code], date].compact.max
      end
    end
    dates
  end
end
