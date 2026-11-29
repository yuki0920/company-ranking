# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SecurityList do
  let(:market) { create(:market, name: 'プライム') }
  let(:industry) { create(:industry, industry_category: create(:industry_category)) }
  let(:rows) do
    [described_class::COLUMNS, [20_251_231, '607A', 'New issuer', market.name, industry.code],
     [20_251_231, 25_935, 'Preferred stock', market.name, industry.code]]
  end

  it 'reimports previously downloaded lists and preserves alphanumeric and preferred share codes' do
    described_class.create!(file_title: 'December', downloaded_at: Date.current)
    2.times { described_class.import!('December', rows, {}) }
    expect(Security.pluck(:code)).to contain_exactly('607A', '25935')
  end

  it 'preserves same-name issuers and delists only codes confirmed by JPX' do
    old = create(:security, code: '7959', name: 'New issuer', market: market, industry: industry)
    other = create(:security, code: '1890', name: 'Toyo', market: market, industry: industry)
    dates = { '7959' => Date.new(2021, 10, 1), '607A' => Date.new(2025, 12, 1) }
    2.times { described_class.import!('December', rows, dates) }
    expect(old.reload.delisted_on).to eq(dates['7959'])
    expect(other.reload.delisted_on).to be_nil
    expect(Security.find_by!(code: '607A').delisted_on).to be_nil
    expect(Security.where(name: old.name).count).to eq(2)
  end

  it 'rolls back all changes when a row cannot be saved' do
    invalid = rows + [[20_251_231, '9999', 'Invalid industry', market.name, 99_999]]
    expect { described_class.import!('December', invalid, {}) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(Security.count).to eq(0)
    expect(described_class.count).to eq(0)
  end
end
