# frozen_string_literal: true

class TrackSecurityListings < ActiveRecord::Migration[7.0]
  def change
    add_column :securities, :last_listed_on, :date
    add_column :securities, :delisted_on, :date
    remove_index :securities, :name, unique: true
    add_index :securities, :name
  end
end
