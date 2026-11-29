# frozen_string_literal: true

require 'csv'
require 'zip'

class EdinetIssuerCodes
  URL = 'https://disclosure2dl.edinet-fsa.go.jp/searchdocument/codelist/Edinetcode.zip'

  def self.for(security_codes)
    response = Faraday.get(URL)
    raise "EDINET code list HTTP #{response.status}" unless response.success?

    mapping = {}
    Zip::File.open_buffer(response.body) do |zip|
      csv = zip.read('EdinetcodeDlInfo.csv').force_encoding('Windows-31J').encode('UTF-8')
      _, headers, *rows = CSV.parse(csv)
      issuer_column = headers.index('ＥＤＩＮＥＴコード')
      stock_column = headers.index('証券コード')
      raise 'Unexpected EDINET code list columns' unless issuer_column && stock_column

      rows.each do |row|
        stock = row[stock_column].to_s
        code = stock.delete_suffix('0')
        mapping[row[issuer_column]] = code if stock.end_with?('0') && security_codes.include?(code)
      end
    end
    mapping
  end
end
