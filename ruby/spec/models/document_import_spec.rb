# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Document do
  let(:industry) { create(:industry, industry_category: create(:industry_category)) }
  let(:security) { create(:security, market: create(:market), industry: industry) }
  let(:document) { create(:document, security: security, net_sales: nil, average_annual_salary: nil, average_age_years: nil) }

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
