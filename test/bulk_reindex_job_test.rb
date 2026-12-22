require_relative "test_helper"

class BulkReindexJobTest < Minitest::Test
  def test_indexes_prepared_batches_before_loading_the_next
    store_names ["First", "Second", "Other"]
    products = Product.where(name: ["First", "Second"]).to_a
    index = Product.searchkick_index
    indexed_names = []

    Product.define_singleton_method(:search_import_batches) do |relation, method_name:, &block|
      relation.each_slice(1) do |batch|
        product = batch.first
        product.name = "#{method_name} #{product.name}"
        block.call(batch)
        indexed_names << index.retrieve(product)["name"]
      end
    end

    Searchkick::BulkReindexJob.perform_now(
      class_name: "Product", record_ids: products.map(&:id), method_name: "search_name"
    )

    assert_equal ["search_name First", "search_name Second"], indexed_names.sort
  ensure
    Product.singleton_class.remove_method(:search_import_batches)
  end

  def test_failed_hook_does_not_complete_the_job
    store_names ["First"]
    index = Product.searchkick_index
    key = Searchkick.batches_key(index.name)
    Searchkick.with_redis { |r| r.call("SADD", key, 1) }
    Product.define_singleton_method(:search_import_batches) do |relation, **, &block|
      block.call(relation)
      raise "Batch preparation failed"
    end

    error = assert_raises(RuntimeError) do
      Searchkick::BulkReindexJob.perform_now(
        class_name: "Product", record_ids: [Product.first.id], batch_id: 1
      )
    end
    assert_equal "Batch preparation failed", error.message
    assert_equal 1, Searchkick.reindex_status(index.name)[:batches_left]
  ensure
    Product.singleton_class.remove_method(:search_import_batches)
    Searchkick.with_redis { |r| r.call("SREM", key, 1) }
  end

  if defined?(ActiveRecord)
    class ScopedProduct < ActiveRecord::Base
      self.table_name = "products"
      searchkick
      scope :search_import, -> { where(name: "Included") }
    end

    def test_uses_search_import_without_a_batch_hook
      store_names ["Included", "Excluded"], reindex: false

      Searchkick::BulkReindexJob.perform_now(
        class_name: ScopedProduct.name, index_name: Product.searchkick_index.name,
        record_ids: Product.pluck(:id)
      )
      Product.searchkick_index.refresh

      assert_search "*", ["Included"], load: false
    end
  end
end
