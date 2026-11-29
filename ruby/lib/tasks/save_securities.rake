# frozen_string_literal: true

namespace :save_securities do
  desc '東証の上場銘柄一覧を取り込む'
  task all: :environment do
    conflicts = SecurityList.sync!
    Rails.logger.info("JPX import finished; deferred codes: #{conflicts.join(', ')}")
  end
end
