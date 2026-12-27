-- GINI SHOP (지니샵) 공용 예약 저장소 스키마 (Supabase SQL Editor에 붙여넣기 후 Run)
create table if not exists public.gini_kv (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);

-- RLS 활성화 (기본 정책: 지니샵 예약 웹 연동용)
alter table public.gini_kv enable row level security;

drop policy if exists "gini_kv_read" on public.gini_kv;
create policy "gini_kv_read" on public.gini_kv
  for select using (true);

drop policy if exists "gini_kv_insert" on public.gini_kv;
create policy "gini_kv_insert" on public.gini_kv
  for insert with check (true);

drop policy if exists "gini_kv_update" on public.gini_kv;
create policy "gini_kv_update" on public.gini_kv
  for update using (true) with check (true);

drop policy if exists "gini_kv_delete" on public.gini_kv;
create policy "gini_kv_delete" on public.gini_kv
  for delete using (true);

-- 실시간 동기화(Realtime) 활성화
alter publication supabase_realtime add table public.gini_kv;
