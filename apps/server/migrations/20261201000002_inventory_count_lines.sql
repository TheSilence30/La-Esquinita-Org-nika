-- migrate:up

-- Phase 2, task 7: a count is closed in one command (CloseInventoryCount);
-- each line keeps when and by whom it was counted, and the server time of
-- the counting device's last pull before it, so the server can tell
-- movements of other devices the expected stock could not include
-- (count_overlap).
alter table inventory_count_lines
  add column counted_at timestamptz not null,
  add column counted_by uuid not null references users (id),
  add column pulled_at  timestamptz;

alter table sync_conflicts drop constraint sync_conflicts_type_check;
alter table sync_conflicts add constraint sync_conflicts_type_check
  check (type in (
    'negative_stock', 'duplicate_barcode', 'duplicate_customer_doc',
    'stale_price', 'closed_cash_session', 'unassigned_cash_movement',
    'duplicate_cash_session', 'count_overlap'));

-- migrate:down
-- Safe on an empty database too (the test schema reset runs every down
-- first). not valid: rolling back never deletes count_overlap conflicts
-- already recorded (nothing is deleted, CLAUDE.md §6.3).
do $$
begin
  if to_regclass('sync_conflicts') is not null then
    alter table sync_conflicts drop constraint if exists
      sync_conflicts_type_check;
    alter table sync_conflicts add constraint sync_conflicts_type_check
      check (type in (
        'negative_stock', 'duplicate_barcode', 'duplicate_customer_doc',
        'stale_price', 'closed_cash_session', 'unassigned_cash_movement',
        'duplicate_cash_session')) not valid;
  end if;
end $$;
alter table if exists inventory_count_lines
  drop column if exists pulled_at,
  drop column if exists counted_by,
  drop column if exists counted_at;
