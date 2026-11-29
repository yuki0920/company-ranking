# frozen_string_literal: true

namespace :save_document_summary do
  desc '書類一覧取得APIからdocumentを取得する'

  # NOTE: 初期化時のみ実行される
  task year: :environment do
    (Time.zone.now.yesterday.years_ago(1).to_date..Time.zone.now.to_date).each do |date|
      save_summary(date)
    end
  end

  # NOTE: 証券リストの更新のタイミングでsecurityがなく保存できなかったdocumentを再取得する
  task month: :environment do
    (Time.zone.now.weeks_ago(5).to_date..Time.zone.now.to_date).each do |date|
      save_summary(date)
    end
  end

  # NOTE: データ取得確認用
  task weeks: :environment do
    (Time.zone.now.weeks_ago(2).to_date..Time.zone.now.to_date).each do |date|
      save_summary(date)
    end
  end

  # NOTE: 毎日の定時実行
  task day: :environment do
    today = Time.zone.now.to_date
    start_date = today.day == 1 ? today.months_ago(1).beginning_of_month : today.yesterday

    (start_date..today).each { |date| save_summary(date) }
    backfill_missing(today.prev_year, today) if today.day == 1
  end

  # NOTE: 指定した月から実行
  # rake save_document_summary:before[3]
  task :before, ['month'] => :environment do |_, args|
    month = args.month.to_i

    (Time.zone.now.yesterday.months_ago(month).to_date..Time.zone.now.to_date).each do |date|
      save_summary(date)
    end
  end

  desc '指定期間を新しい日から調べ、報告書がない銘柄の直近の有価証券報告書を取得する'
  task :missing, %i[from to] => :environment do |_, args|
    first = Date.iso8601(args.fetch(:from))
    last = Date.iso8601(args.fetch(:to))
    raise ArgumentError, 'from must be on or before to' if first > last

    backfill_missing(first, last)
  end

  def backfill_missing(first, last)
    codes = Security.where(delisted_on: nil).where.missing(:documents).pluck(:code).to_set
    return if codes.empty?

    issuer_codes = EdinetIssuerCodes.for(codes)
    last.step(first, -1) do |date|
      break if codes.empty?

      Document.save_summary(date, security_codes: codes, issuer_codes: issuer_codes)
      codes.subtract(Document.where(security_code: codes.to_a).distinct.pluck(:security_code))
    end
    Rails.logger.info("No annual filing found in the requested period: #{codes.to_a.sort.join(', ')}")
  end

  def save_summary(date)
    Rails.logger.info("#{date}分の書類取得開始")
    Document.save_summary(date)
    Rails.logger.info("#{date}分の書類取得終了")
  end
end
