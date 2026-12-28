-- GINI SHOP (지니샵) 방문자·유입경로 통계 RPC
-- Supabase SQL Editor에 그대로 붙여 넣고 Run 버튼을 눌러 주세요.
-- 개인정보(이름·전화번호·IP)는 전혀 저장하지 않고 날짜·경로별 숫자만 저장합니다.

create or replace function public.gini_track_visit(p_source text default 'direct')
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_raw text := lower(trim(coalesce(p_source, 'direct')));
  v_src text;
  v_date text := to_char(now() at time zone 'Asia/Seoul', 'YYYY-MM-DD');
  v_key text := 'gini_v1_visits_' || v_date;
  v_doc jsonb;
  v_total int;
  v_sources jsonb;
  v_src_cnt int;
begin
  if v_raw in ('kakao', 'kakaotalk', 'kt', 'ch', 'kakaochannel') then
    v_src := 'kakao';
  elsif v_raw in ('insta', 'instagram', 'ig') then
    v_src := 'insta';
  elsif v_raw in ('blog', 'naverblog') then
    v_src := 'blog';
  elsif v_raw in ('naver', 'place', 'map', 'naverplace') then
    v_src := 'naver';
  else
    v_src := 'direct';
  end if;

  -- 같은 날짜 동시 방문 시 숫자가 덮어써지지 않도록 트랜잭션 잠금
  perform pg_advisory_xact_lock(hashtext(v_key));

  select value::jsonb into v_doc
  from public.gini_kv
  where key = v_key;

  if v_doc is null or jsonb_typeof(v_doc) <> 'object' then
    v_doc := jsonb_build_object('date', v_date, 'total', 0, 'sources', '{}'::jsonb);
  end if;

  v_total := coalesce((v_doc->>'total')::int, 0) + 1;
  v_sources := coalesce(v_doc->'sources', '{}'::jsonb);
  v_src_cnt := coalesce((v_sources->>v_src)::int, 0) + 1;
  v_sources := jsonb_set(v_sources, array[v_src], to_jsonb(v_src_cnt), true);

  v_doc := jsonb_build_object(
    'date', v_date,
    'total', v_total,
    'sources', v_sources
  );

  insert into public.gini_kv(key, value, updated_at)
  values (v_key, v_doc::text, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();

  return true;
end;
$$;

grant execute on function public.gini_track_visit(text) to anon, authenticated;
