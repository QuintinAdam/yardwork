# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "tmpdir"
require "yardwork/rails/structure_sql_cleaner"

class StructureSqlCleanerTest < Minitest::Test
  def test_rewrites_create_schema_idempotently
    sql = <<~SQL
      SET statement_timeout = 0;
      CREATE SCHEMA public;
      CREATE SCHEMA custom_schema;
      CREATE TABLE public.users (id bigint NOT NULL);
    SQL
    expected = <<~SQL
      SET statement_timeout = 0;
      CREATE SCHEMA IF NOT EXISTS public;
      CREATE SCHEMA custom_schema;
      CREATE TABLE public.users (id bigint NOT NULL);
    SQL

    cleaned = Yardwork::Rails::StructureSqlCleaner.clean(sql)

    assert_equal expected, cleaned
    assert_equal cleaned, Yardwork::Rails::StructureSqlCleaner.clean(cleaned)
  end

  def test_supports_multiple_schemas_and_search_path_normalization
    sql = <<~SQL
      SET search_path TO public, ext;
      CREATE SCHEMA public;
      CREATE SCHEMA tenant_a;
      CREATE TABLE tenant_a.items (id bigint NOT NULL);
    SQL
    expected = <<~SQL
      SET search_path TO public;
      CREATE SCHEMA IF NOT EXISTS public;
      CREATE SCHEMA IF NOT EXISTS tenant_a;
      CREATE TABLE tenant_a.items (id bigint NOT NULL);
    SQL

    cleaned = Yardwork::Rails::StructureSqlCleaner.clean(sql, schemas: %w[public tenant_a], search_path: "public")

    assert_equal expected, cleaned
  end

  def test_clean_file_updates_only_when_changed
    dir = File.realpath(Dir.mktmpdir("yardwork-cleaner-test"))
    path = File.join(dir, "structure.sql")
    File.write(path, "CREATE SCHEMA public;\nCREATE TABLE items (id bigint);\n")

    assert Yardwork::Rails::StructureSqlCleaner.clean_file!(path)
    assert_equal "CREATE SCHEMA IF NOT EXISTS public;\nCREATE TABLE items (id bigint);\n", File.read(path)
    refute Yardwork::Rails::StructureSqlCleaner.clean_file!(path)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  def test_handles_quoted_schema_trailing_spaces_and_crlf
    sql = "CREATE SCHEMA \"public\" ;  \r\nCREATE TABLE users (id bigint);\r\n"
    cleaned = Yardwork::Rails::StructureSqlCleaner.clean(sql)

    assert_equal "CREATE SCHEMA IF NOT EXISTS public;\r\nCREATE TABLE users (id bigint);\r\n", cleaned
  end
end
