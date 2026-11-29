# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Document do
  let(:industry) { create(:industry, industry_category: create(:industry_category)) }
  let(:security) { create(:security, market: create(:market), industry: industry) }
  let(:document) { create(:document, security: security, net_sales: nil, average_annual_salary: nil, average_age_years: nil) }

  it 'matches prelisting annual reports to the current code using the EDINET issuer code' do
    filing = { ordinanceCode: '010', formCode: '040000', docTypeCode: '120', xbrlFlag: '1', withdrawalStatus: '0',
               edinetCode: 'E42126', secCode: '00000', docID: 'S100Z0VF', filerName: 'Issuer',
               periodStart: '2025-01-01', periodEnd: '2025-12-31', submitDateTime: '2026-09-07 10:00' }
    allow(Faraday).to receive(:get).and_return(Faraday::Response.new(status: 200, body: { results: [filing] }.to_json))
    codes = Set[security.code]
    2.times { described_class.save_summary(Date.new(2026, 9, 7), security_codes: codes, issuer_codes: { 'E42126' => security.code }) }
    expect(security.documents.pluck(:document_id, :submitted_at)).to eq([['S100Z0VF', Date.new(2026, 9, 7)]])
  end

  it 'uses the filing period when an annual report also includes a later interim period' do
    doc = document
    contexts = <<~XML
      <resources><context id="InterimDuration"><period><startDate>2022-04-01</startDate><endDate>2022-09-30</endDate></period></context>
      <context id="Prior1YearDuration"><period><startDate>2021-04-01</startDate><endDate>2022-03-31</endDate></period></context></resources>
    XML
    facts = <<~HTML
      <ix:nonFraction name="jpcrp_cor:NetSalesSummaryOfBusinessResults" contextRef="Prior1YearDuration" scale="6">300</ix:nonFraction>
      <ix:nonFraction name="jpcrp_cor:NetSalesSummaryOfBusinessResults" contextRef="InterimDuration" scale="6">160</ix:nonFraction>
    HTML
    zip = Zip::OutputStream.write_buffer do |out|
      out.put_next_entry('XBRL/PublicDoc/0000000_header_jpcrp040000-test_ixbrl.htm')
      out.write(contexts)
      out.put_next_entry('XBRL/PublicDoc/0101010_honbun_jpcrp040000-test_ixbrl.htm')
      out.write(facts)
    end
    allow(Faraday).to receive(:get).and_return(Faraday::Response.new(status: 200, body: zip.string))
    doc.import_details!(fill_missing: true)
    expect(doc.reload.net_sales).to eq(300_000_000)
  end

  it 'recovers only missing fields from a split report, including issuer-specific sales and salary scale' do
    pages = {
      '0101010' => '<ix:nonFraction name="issuer:SalesAndFinancialServicesRevenueIFRSKeyFinancialData" contextRef="CurrentYearDuration" scale="6">12,479,620</ix:nonFraction>',
      '0104020' => '<ix:nonFraction name="jpcrp_cor:AverageAnnualSalaryInformationAboutReportingCompanyInformationAboutEmployees" contextRef="CurrentYearInstant_NonConsolidatedMember" scale="3">12,887</ix:nonFraction>'
    }
    zip = Zip::OutputStream.write_buffer do |out|
      pages.each do |prefix, html|
        out.put_next_entry("XBRL/PublicDoc/#{prefix}_test_ixbrl.htm")
        out.write(html)
      end
    end
    allow(Faraday).to receive(:get).and_return(Faraday::Response.new(status: 200, body: zip.string))
    document.import_details!(fill_missing: true)
    expect(document.reload).to have_attributes(net_sales: 12_479_620_000_000, average_annual_salary: 12_887_000,
                                               average_age_years: nil, last_year_net_sales: 303_616_000_000)
  end
end
