# frozen_string_literal: true

namespace :save_securities do
  desc '東証の上場銘柄一覧を取り込む'
  task all: :environment do
    SecurityList.sync!
  end
end
