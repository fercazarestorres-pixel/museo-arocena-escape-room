create or replace function public.arx_pilot_comparison() returns jsonb
language sql stable security definer set search_path='' as $$
  with selected as (
    select s.id, row_number() over(order by s.started_at,s.id) as n, public.arx_metrics(s.id) as m
    from public.arx_sessions s
    where s.snippet='fernando' and s.version='v1.0.0' and s.role='ensayo' and s.status in ('finished','abandoned')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'session','Ensayo '||n,'version',m->>'version','status',m->>'status',
    'duration_seconds',(m->>'elapsed')::int,'door_seconds',(m->>'door_seconds')::numeric,
    'stations',(m->>'solved')::int,'attempts',(m->>'attempts')::int,'errors',(m->>'errors')::int,
    'hints',(m->>'hints')::int,'criterion_met',(m->>'success')::boolean
  ) order by n),'[]'::jsonb) from selected;
$$;
revoke execute on function public.arx_pilot_comparison() from public,anon,authenticated;
grant execute on function public.arx_pilot_comparison() to anon,authenticated;