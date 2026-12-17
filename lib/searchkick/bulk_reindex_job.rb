module Searchkick
  class BulkReindexJob < Searchkick.parent_job.constantize
    queue_as { Searchkick.queue_name }

    # cluster: pins the job to one cluster. Omit it - as most callers should -
    # and the worker resolves the model's own cluster at execution time.
    def perform(class_name:, record_ids: nil, index_name: nil, cluster: nil, method_name: nil, batch_id: nil, min_id: nil, max_id: nil, ignore_missing: nil, on_missing: nil, full_reindex_method_name: nil)
      on_missing = Searchkick.normalize_on_missing(on_missing, ignore_missing)
      model = Searchkick.load_model(class_name)
      index = model.searchkick_index(name: index_name, cluster: cluster&.to_sym)

      record_ids ||= min_id..max_id

      relation = Searchkick.scope(model)
      relation = Searchkick.load_records(relation, record_ids)
      indexer = RecordIndexer.new(index)
      each_import_batch(model, relation, method_name) do |records|
        indexer.reindex(
          records,
          mode: :inline,
          method_name: method_name,
          on_missing: on_missing,
          full: false,
          full_reindex_method_name: full_reindex_method_name
        )
      end
      RelationIndexer.new(index).batch_completed(batch_id) if batch_id
    end

    private

    def each_import_batch(model, relation, method_name, &block)
      if model.respond_to?(:search_import_batches)
        model.search_import_batches(relation, method_name: method_name, &block)
      else
        relation = relation.search_import if relation.respond_to?(:search_import)
        yield relation
      end
    end
  end
end
