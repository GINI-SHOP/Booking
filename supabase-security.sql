-- GINI SHOP (지니샵) 보안 잠금 SQL (Supabase SQL Editor에 붙여넣고 Run)

-- 1. 직접 테이블 접근 전면 차단 (anon이 테이블/개인정보/비밀번호를 절대 못 읽게)
revoke all on public.gini_kv from anon, authenticated;
drop policy if exists "gini_kv_read" on public.gini_kv;
drop policy if exists "gini_kv_insert" on public.gini_kv;
drop policy if exists "gini_kv_update" on public.gini_kv;
drop policy if exists "gini_kv_delete" on public.gini_kv;

-- 2. 내부용: 비밀번호 검증 헬퍼
create or replace function public._gini_check_pin(p_pin text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select coalesce((select value from public.gini_kv where key = 'gini_v1_pin'), '1234') = coalesce(p_pin, '');
$$;
revoke all on function public._gini_check_pin(text) from public, anon, authenticated;

-- 3. 공개 부트스트랩 (메뉴/시간표/공지/샵정보 + 예약 마감 시간만, 개인정보 0건)
create or replace function public.gini_public_bootstrap()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_shop text;
  v_schedule text;
  v_menus text;
  v_notices text;
  v_slots jsonb := '[]'::jsonb;
begin
  select value into v_shop from public.gini_kv where key = 'gini_v1_shop';
  select value into v_schedule from public.gini_kv where key = 'gini_v1_schedule';
  select value into v_menus from public.gini_kv where key = 'gini_v1_menus';
  select value into v_notices from public.gini_kv where key = 'gini_v1_notices';

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', (value::jsonb)->>'date',
    'time', (value::jsonb)->>'time',
    'status', (value::jsonb)->>'status'
  )), '[]'::jsonb)
  into v_slots
  from public.gini_kv
  where key like 'gini_v1_res_%'
    and key <> 'gini_v1_res_index'
    and (value::jsonb)->>'status' in ('pending','approved_unpaid','on_hold','confirmed');

  return jsonb_build_object(
    'shop', v_shop,
    'schedule', v_schedule,
    'menus', v_menus,
    'notices', v_notices,
    'occupied_slots', v_slots
  );
end;
$$;
grant execute on function public.gini_public_bootstrap() to anon, authenticated;

-- 4. 손님 예약 생성 (무조건 pending 상태로만 저장)
create or replace function public.gini_create_booking(p_res jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id text := p_res->>'id';
  v_date text := p_res->>'date';
  v_time text := p_res->>'time';
  v_name text := trim(coalesce(p_res->>'name', ''));
  v_phone text := trim(coalesce(p_res->>'phone', ''));
  v_idx jsonb;
  v_clean jsonb;
begin
  if v_id is null or v_id = '' or v_name = '' or v_phone = '' or v_date is null or v_time is null then
    raise exception '필수 정보가 누락되었습니다.';
  end if;
  -- 같은 날짜·시간에 동시 요청이 들어와도 먼저 도착한 1건만 통과하도록 트랜잭션 잠금
  perform pg_advisory_xact_lock(hashtext('gini_slot_' || v_date || '_' || v_time));
  if exists (
    select 1 from public.gini_kv
    where key like 'gini_v1_res_%' and key <> 'gini_v1_res_index'
      and (value::jsonb)->>'date' = v_date
      and (value::jsonb)->>'time' = v_time
      and (value::jsonb)->>'status' in ('pending','approved_unpaid','on_hold','confirmed')
  ) then
    raise exception '이미 예약된 시간입니다.';
  end if;

  v_clean := p_res || jsonb_build_object('status', 'pending');
  insert into public.gini_kv(key, value, updated_at)
  values ('gini_v1_res_' || v_id, v_clean::text, now())
  on conflict (key) do nothing;

  select coalesce(value::jsonb, '[]'::jsonb) into v_idx
  from public.gini_kv where key = 'gini_v1_res_index';
  if v_idx is null then v_idx := '[]'::jsonb; end if;
  if not (v_idx ? v_id) then
    v_idx := jsonb_build_array(v_id) || v_idx;
  end if;
  insert into public.gini_kv(key, value, updated_at)
  values ('gini_v1_res_index', v_idx::text, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return v_clean;
end;
$$;
grant execute on function public.gini_create_booking(jsonb) to anon, authenticated;

-- 5. 손님 본인 예약 조회 (이름 + 휴대폰 번호 숫자 모두 일치할 때만 반환)
create or replace function public.gini_lookup_bookings(p_name text, p_phone text)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(value::jsonb order by ((value::jsonb)->>'createdAt')::bigint desc), '[]'::jsonb)
  from public.gini_kv
  where key like 'gini_v1_res_%'
    and key <> 'gini_v1_res_index'
    and lower(trim(coalesce((value::jsonb)->>'name', ''))) = lower(trim(coalesce(p_name, '')))
    and regexp_replace(coalesce((value::jsonb)->>'phone', ''), '\D', '', 'g') = regexp_replace(coalesce(p_phone, ''), '\D', '', 'g')
    and regexp_replace(coalesce(p_phone, ''), '\D', '', 'g') <> '';
$$;
grant execute on function public.gini_lookup_bookings(text, text) to anon, authenticated;

-- 6. 관리자 로그인 확인 (비밀번호는 서버에서만 검증, 절대 노출 안 됨)
create or replace function public.gini_admin_login(p_pin text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select public._gini_check_pin(p_pin);
$$;
grant execute on function public.gini_admin_login(text) to anon, authenticated;

-- 7. 관리자 전체 데이터 조회 (비밀번호 일치 시에만)
create or replace function public.gini_admin_get_all(p_pin text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_out jsonb;
begin
  if not public._gini_check_pin(p_pin) then
    raise exception 'unauthorized';
  end if;
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb)
  into v_out
  from public.gini_kv
  where key <> 'gini_v1_pin';
  return v_out;
end;
$$;
grant execute on function public.gini_admin_get_all(text) to anon, authenticated;

-- 8. 관리자 설정/예약 저장 (비밀번호 일치 시에만)
create or replace function public.gini_admin_set(p_pin text, p_key text, p_value text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public._gini_check_pin(p_pin) then
    raise exception 'unauthorized';
  end if;
  insert into public.gini_kv(key, value, updated_at)
  values (p_key, p_value, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return true;
end;
$$;
grant execute on function public.gini_admin_set(text, text, text) to anon, authenticated;

-- 9. 관리자 삭제 (비밀번호 일치 시에만)
create or replace function public.gini_admin_delete(p_pin text, p_key text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public._gini_check_pin(p_pin) then
    raise exception 'unauthorized';
  end if;
  if p_key = 'gini_v1_pin' then
    raise exception 'cannot delete pin';
  end if;
  delete from public.gini_kv where key = p_key;
  return true;
end;
$$;
grant execute on function public.gini_admin_delete(text, text) to anon, authenticated;
