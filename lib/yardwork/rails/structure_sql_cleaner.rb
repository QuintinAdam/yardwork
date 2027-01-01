# frozen_string_literal: true

module Yardwork
  module Rails
    module StructureSqlCleaner
      module_function

      def clean(sql, schemas: %w[public], search_path: nil)
        result = sql.dup
        Array(schemas).each do |schema|
          escaped = Regexp.escape(schema.to_s)
          result = result.gsub(
            /^CREATE SCHEMA (?:"#{escaped}"|#{escaped})[ \t]*;[ \t]*(?=\r?\n|\z)/,
            "CREATE SCHEMA IF NOT EXISTS #{schema};"
          )
        end

        if search_path
          result = result.gsub(/^SET search_path TO .*[ \t]*;[ \t]*(?=\r?\n|\z)/, "SET search_path TO #{search_path};")
        end

        result
      end

      def clean_file!(path, schemas: %w[public], search_path: nil) # rubocop:disable Naming/PredicateMethod
        return false unless File.file?(path)

        original = File.read(path)
        cleaned = clean(original, schemas: schemas, search_path: search_path)
        return false if cleaned == original

        File.write(path, cleaned)
        true
      end
    end
  end
end
