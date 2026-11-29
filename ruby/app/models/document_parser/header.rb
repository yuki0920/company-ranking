# frozen_string_literal: true

class DocumentParser::Header
  require 'open-uri'

  def self.period_context(html, start_date, end_date)
    Nokogiri::XML(html).xpath('//*[local-name()="context"]').each do |context|
      year = context['id'].to_s[/\A(CurrentYear|Prior\d+Year)Duration(?:_NonConsolidatedMember)?\z/, 1]
      next unless year

      period = context.at_xpath('./*[local-name()="period"]')
      next unless period

      return year if period.at_xpath('./*[local-name()="startDate"]')&.text == start_date.iso8601 &&
                     period.at_xpath('./*[local-name()="endDate"]')&.text == end_date.iso8601
    end
    raise "Missing annual period #{start_date}..#{end_date}"
  end

  def initialize(src_path)
    @src_path = src_path
    @document = Document::Header.new
  end

  def parse
    html = URI.open(@src_path).read
    parsed_html = Nokogiri::HTML.parse(html)

    parsed_html.css('nonnumeric').each do |element|
      case element.attr('name')
      when 'jpcrp_cor:FilingDateCoverPage'
        @document.submitted_at = element.children.find { |child| child.text.present? }.text.strip
      when 'jpcrp_cor:FiscalYearCoverPage'
        @document.fiscal_year = element.children.find { |child| child.text.present? }.text.strip
      when 'jpcrp_cor:CompanyNameCoverPage'
        @document.company_name = element.children.find { |child| child.text.present? }.text.strip
      when 'jpcrp_cor:CompanyNameInEnglishCoverPage'
        @document.company_name_en = element.children.find { |child| child.text.present? }.text.strip
      when 'jpcrp_cor:TitleAndNameOfRepresentativeCoverPage'
        @document.representative = element.children.find { |child| child.text.present? }.text.strip
      when 'jpcrp_cor:AddressOfRegisteredHeadquarterCoverPage'
        @document.head_office_location = element.children.find { |child| child.text.present? }.text.strip
      end
    end

    @document
  end
end

class Document::Header
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :submitted_at, :string
  attribute :fiscal_year, :string
  attribute :company_name, :string
  attribute :company_name_en, :string
  attribute :representative, :string
  attribute :head_office_location, :string
end
