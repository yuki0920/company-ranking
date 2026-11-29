# frozen_string_literal: true

namespace :save_document_detail do
  desc '未処理の有価証券報告書を解析する'
  task batch: :environment do
    import_documents(Document.where(details_searched_at: nil))
  end

  task :target, [:document_id] => :environment do |_, args|
    Document.find_by!(document_id: args.fetch(:document_id)).import_details!
  end

  task net_sales: :environment do
    import_documents(Document.where(net_sales: nil))
  end

  desc '指定時刻より前に処理した書類のうち、従業員情報か売上が欠けた書類を再解析する'
  task :reparse, %i[cutoff first_id last_id] => :environment do |_, args|
    cutoff = Time.iso8601(args.fetch(:cutoff))
    documents = Document.where(details_searched_at: ...cutoff)
                        .where(Document::RECOVERY_FIELDS.map { |field| "#{field} IS NULL" }.join(' OR '))
    documents = documents.where(id: Integer(args.first_id)..) if args.first_id
    documents = documents.where(id: ..Integer(args.last_id)) if args.last_id
    import_documents(documents, fill_missing: true)
  end

  def import_documents(documents, fill_missing: false)
    failures = []
    documents.find_each do |document|
      document.import_details!(fill_missing: fill_missing)
      sleep 0.3
    rescue StandardError => e
      Rails.logger.error("#{document.document_id}: #{e.class}")
      failures << document.document_id
    end
    raise "Failed to import: #{failures.join(', ')}" if failures.any?
  end
end
