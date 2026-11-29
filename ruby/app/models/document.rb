# frozen_string_literal: true

class Document < ApplicationRecord
  # NOTE: 書類一覧APIのresultsの1要素
  # {
  #   :seqNumber=>50,
  #   :docID=>"S100L175",
  #   :edinetCode=>"E02302",
  #   :secCode=>"77180",
  #   :JCN=>"9080001002327",
  #   :filerName=>"スター精密株式会社",
  #   :fundCode=>nil,
  #   :ordinanceCode=>"010",
  #   :formCode=>"030000",
  #   :docTypeCode=>"120",
  #   :periodStart=>"2020-01-01",
  #   :periodEnd=>"2020-12-31",
  #   :submitDateTime=>"2021-03-26 09:16",
  #   :docDescription=>"有価証券報告書－第96期(令和2年1月1日－令和2年12月31日)",
  #   :issuerEdinetCode=>nil,
  #   :subjectEdinetCode=>nil,
  #   :subsidiaryEdinetCode=>nil,
  #   :currentReportReason=>nil,
  #   :parentDocID=>nil,
  #   :opeDateTime=>nil,
  #   :withdrawalStatus=>"0",
  #   :docInfoEditStatus=>"0",
  #   :disclosureStatus=>"0",
  #   :xbrlFlag=>"1",
  #   :pdfFlag=>"1",
  #   :attachDocFlag=>"1",
  #   :englishDocFlag=>"0"
  # }

  require 'tmpdir'
  require 'zip'

  EDINET_API_KEY = ENV.fetch('EDINET_API_KEY', nil)
  DOC_LIST_URL = 'https://api.edinet-fsa.go.jp/api/v2/documents.json'
  DOC_URL = 'https://api.edinet-fsa.go.jp/api/v2/documents'
  ANNUAL_FORMS = %w[030000 040000].freeze
  PUBLIC_REPORT = %r{\AXBRL/PublicDoc/(\d{7})_[^/]+_ixbrl\.htm\z}.freeze
  RECOVERY_FIELDS = %w[average_annual_salary average_age_years average_length_of_service_years number_of_employees last_year_net_sales net_sales].freeze

  belongs_to :security, foreign_key: 'security_code', primary_key: 'code'

  validates :document_id, uniqueness: true, presence: true
  validates :filer_name, presence: true
  validates :security_code, presence: true
  validates :period_started_at, presence: true
  validates :period_ended_at, presence: true

  class << self
    def save_summary(date, security_codes: nil, issuer_codes: {})
      # NOTE: type=1がメタデータのみ、2がメタデータ+書類一覧
      params = { date: date, type: 2, 'Subscription-Key': EDINET_API_KEY }
      response = Faraday.get(DOC_LIST_URL, params)

      unless response.status == 200
        Rails.logger.error("status: #{response.status}, body: #{response.body}")

        raise "#{date}の書類一覧取得に失敗しました"
      end

      body = JSON.parse(response.body, symbolize_names: true)

      # ordinanceCode: 府令コード
      # formCode: 様式コード
      transaction do
        documents = body.fetch(:results).select do |document|
          document[:ordinanceCode] == '010' && ANNUAL_FORMS.include?(document[:formCode]) &&
            document[:docTypeCode] == '120' && document[:withdrawalStatus] == '0' && document[:xbrlFlag] == '1'
        end

        documents.each do |document|
          edinet_code = document[:edinetCode]
          next unless edinet_code

          stock = document[:secCode]
          security_code = if stock.blank? || stock == '00000'
            issuer_codes[edinet_code]
          else
            stock.delete_suffix('0')
          end
          next unless security_code
          next if security_codes&.exclude?(security_code)
          next unless Security.exists?(code: security_code)

          # NOTE: バッチ処理日より1年古いレコードを削除する HerokuのPostgresのレコード数10,000を超過させないため
          Document.where(security_code: security_code).where(submitted_at: ...Time.zone.today.ago(1.year)).destroy_all unless security_codes

          document_id = document[:docID]
          next if Document.find_by(document_id: document_id)

          submitted_at = document[:submitDateTime].present? ? Date.parse(document[:submitDateTime]) : nil

          create!(
            document_id: document_id,
            edinet_code: edinet_code,
            filer_name: document[:filerName],
            security_code: security_code,
            period_started_at: document[:periodStart],
            period_ended_at: document[:periodEnd],
            submitted_at: submitted_at
          )
        rescue ActiveRecord::RecordInvalid => e
          # NOTE: security.codeが存在しない場合に発生
          raise "docID: #{document_id} #{e}"
        end
      end
    end
  end

  def import_details!(fill_missing: false)
    params = { type: 1, 'Subscription-Key': EDINET_API_KEY }
    response = Faraday.get("#{DOC_URL}/#{document_id}", params)
    raise "#{document_id}: EDINET HTTP #{response.status}" unless response.success?

    Dir.mktmpdir('edinet') do |dir|
      Zip::File.open_buffer(response.body) do |zip|
        public_pages = zip.entries.select { |entry| PUBLIC_REPORT.match?(entry.name) }
        financial_page = public_pages.find { |entry| File.basename(entry.name).start_with?('0101010_') }
        financial_path = File.join(dir, 'financial.htm')
        raise "Missing financial summary in #{document_id}" unless financial_page

        header = public_pages.find { |entry| File.basename(entry.name).start_with?('0000000_') }
        year = if financial_page.name.include?('_jpcrp040000-')
          raise "Missing period contexts in #{document_id}" unless header

          DocumentParser::Header.period_context(header.get_input_stream.read, period_started_at, period_ended_at)
        else
          'CurrentYear'
        end
        financial_page.extract(financial_path)
        employee_pages = (public_pages - [financial_page]).lazy.filter_map do |entry|
          html = entry.get_input_stream.read
          html if html.include?('InformationAboutReportingCompanyInformationAboutEmployees')
        end
        financials = DocumentParser::CorporateInformation.new(financial_path, year: year).parse(employee_pages).attributes
        fields = if fill_missing
          financials.slice(*RECOVERY_FIELDS).compact
        else
          raise "Missing report header in #{document_id}" unless header

          header_path = File.join(dir, 'header.htm')
          header.extract(header_path)
                   # The list API supplies the filing date in ISO format.
          DocumentParser::Header.new(header_path).parse.attributes.except('submitted_at').merge(financials)
        end

        with_lock do
          fields = fields.select { |field, _| self[field].nil? } if fill_missing
          update!(fields.merge(details_searched_at: Time.current))
        end
      end
    end
  end
end
