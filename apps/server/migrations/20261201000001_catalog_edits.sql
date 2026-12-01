-- migrate:up

-- Phase 2, task 5: every online catalog edit (POST /catalog/edits), once per
-- request_id, with the answer it got. A retry after a dropped connection
-- gets the same answer instead of "the product changed" (user, 2026-12-01).
-- Written in the same transaction as the edit, so a stored answer always
-- means the edit is saved.
create table catalog_edits (
  request_id uuid primary key,
  user_id    uuid not null references users (id),
  device_id  uuid not null,
  type       text not null,
  payload    jsonb not null,
  response   jsonb,
  at         timestamptz not null default now()
);

-- The price history of a presentation, newest first (the product sheet).
create index price_changes_presentation_idx
  on price_changes (presentation_id, at desc);

-- migrate:down
drop index if exists price_changes_presentation_idx;
drop table if exists catalog_edits;
