defmodule PotokIde.Repo.Migrations.IndexCollectionPagesAndFeedOrder do
  use Ecto.Migration

  # Built and dropped concurrently, so writes go on meanwhile.
  @disable_ddl_transaction true
  @disable_migration_lock true

  # A page of an app's collection, newest first (`AppData.collection_query/3`
  # under the group's own description). `values_collection_id_index` holds it,
  # but `alt_description_id IS NULL` gives Postgres no order by id, so it walks
  # the group's data values back by id and skips everything newer from other
  # collections: 50,000 skipped rows and 7.5 ms for a page of an old
  # collection of 100,000, 0.06 ms with this one. Without `is_data` in its
  # condition Postgres priced both the same and kept the walk.
  #
  # A site's articles and a feed's stories, newest published first
  # (`Social.list_visible_child_groups_newest_first/3` and the searches paged
  # like it): only `parent_id` was indexed, so every visible child was read
  # and sorted for each page, 7-8 ms for a section of 20,000, 0.4-0.5 ms with
  # this one. None of its columns changes when a value is posted, so the
  # update of `last_value_at` stays HOT.
  def up do
    execute """
    CREATE INDEX CONCURRENTLY IF NOT EXISTS values_collection_home_id_index
    ON "values" (group_id, collection, id)
    WHERE alt_description_id IS NULL AND collection IS NOT NULL AND is_data
    """

    execute """
    CREATE INDEX CONCURRENTLY IF NOT EXISTS groups_feed_order_index
    ON groups (parent_id, (COALESCE(published_at, inserted_at)) DESC, id DESC)
    WHERE parent_value_id IS NULL AND is_direct = false
    """
  end

  def down do
    execute "DROP INDEX CONCURRENTLY IF EXISTS groups_feed_order_index"
    execute "DROP INDEX CONCURRENTLY IF EXISTS values_collection_home_id_index"
  end
end
