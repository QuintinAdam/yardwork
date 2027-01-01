# frozen_string_literal: true

ActiveRecord::Schema[8.0].define(version: 2025_01_01_000001) do
  enable_extension "pg_catalog.plpgsql"

  create_table "widgets", force: :cascade do |t|
    t.string "name", null: false
    t.timestamps
  end
end
