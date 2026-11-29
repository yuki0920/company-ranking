# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SecurityList do
  let(:market) { create(:market, name: 'プライム') }
  let(:industry) { create(:industry, industry_category: create(:industry_category)) }
  let(:rows) do
    [described_class::COLUMNS, [20_261_031, '607A', 'New issuer', market.name, industry.code],
     [20_261_031, 25_935, 'Preferred stock', market.name, industry.code]]
  end

  it 'reimports previously downloaded lists and preserves alphanumeric and preferred share codes' do
    described_class.create!(file_title: 'October', downloaded_at: Date.current)
    2.times { described_class.import!('October', rows) }
    expect(Security.pluck(:code)).to contain_exactly('607A', '25935')
  end

  it 'does not lose an issuer or skip other rows when a historical name is reused' do
    create(:security, code: '7959', name: 'New issuer', market: market, industry: industry)
    expect(described_class.import!('October', rows)).to eq(['607A'])
    expect(Security.pluck(:code)).to contain_exactly('7959', '25935')
    expect(described_class.where(file_title: 'October')).not_to exist
  end
end
