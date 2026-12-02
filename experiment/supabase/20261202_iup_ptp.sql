create table if not exists public.arx_sessions (
 id uuid primary key, token uuid not null, snippet text not null check(snippet in ('fernando','ramon','adolfo')),
 role text not null check(role in ('companero','profesor','ensayo')), version text not null check(version='v1.0.0'),
 started_at timestamptz not null default clock_timestamp(), ended_at timestamptz, status text not null default 'active' check(status in ('active','finished','abandoned'))
);
create table if not exists public.arx_events (
 id uuid primary key, session_id uuid not null references public.arx_sessions(id), at timestamptz not null default clock_timestamp(),
 task integer not null check(task between 0 and 4), action text not null check(action in ('screen','first_click','guide','start_game','first_clue','return_rules','resume','hint','attempt','solve','door','zoom','answer','explanation','review','help','finish','abandon','mark','recap')),
 data jsonb not null default '{}' check(jsonb_typeof(data)='object' and octet_length(data::text)<=2048)
);
create index if not exists arx_events_session_at on public.arx_events(session_id,at);
alter table public.arx_sessions enable row level security;
alter table public.arx_events enable row level security;
revoke all on public.arx_sessions,public.arx_events from public,anon,authenticated;
create or replace function public.arx_start(p_id uuid,p_token uuid,p_snippet text,p_role text,p_version text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.arx_sessions;
begin
 if p_snippet in ('fernando','adolfo') and p_role<>'ensayo' then raise exception 'Calibración visual pendiente; solo ensayo'; end if;
 insert into public.arx_sessions(id,token,snippet,role,version) values(p_id,p_token,p_snippet,p_role,p_version) on conflict(id) do nothing;
 select * into s from public.arx_sessions where id=p_id and token=p_token;
 if not found then raise exception 'Sesión inválida'; end if;
 return jsonb_build_object('id',s.id,'started_at',s.started_at,'status',s.status);
end; $$;
create or replace function public.arx_event(p_id uuid,p_token uuid,p_event uuid,p_task int,p_action text,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.arx_sessions; t timestamptz; begin
 select * into s from public.arx_sessions where id=p_id and token=p_token for update;
 if not found then raise exception 'Sesión inválida'; end if;
 if exists(select 1 from public.arx_events where id=p_event and session_id=p_id) then return jsonb_build_object('saved',true); end if;
 if s.status<>'active' then raise exception 'Sesión cerrada'; end if;
 t:=clock_timestamp();
 if p_action='finish' and t-s.started_at<interval '10 minutes' and s.role<>'ensayo' then raise exception 'Sesión menor a diez minutos'; end if;
 insert into public.arx_events(id,session_id,at,task,action,data) values(p_event,p_id,t,p_task,p_action,p_data);
 if p_action in ('finish','abandon') then update public.arx_sessions set ended_at=t,status=case when p_action='finish' then 'finished' else 'abandoned' end where id=p_id; end if;
 return jsonb_build_object('saved',true,'at',t);
end; $$;
create or replace function public.arx_metrics(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
with s as (select * from public.arx_sessions where id=p_id),
e as (select * from public.arx_events where session_id=p_id),
firsts as (select distinct on (task) task,data from e where action='answer' order by task,at,id),
m as (select s.id,s.snippet,s.role,s.version,s.status,s.started_at,s.ended_at,
 extract(epoch from (coalesce(s.ended_at,(select max(at) from e),s.started_at)-s.started_at))::int as elapsed,
 extract(epoch from ((select min(at) from e where action='door')-(select min(at) from e where action='screen' and task=1))) as door_seconds,
 extract(epoch from ((select min(at) from e where action='first_clue')-(select min(at) from e where action='screen' and task=0 and data->>'name'='portada'))) as access_seconds,
 (select count(distinct task) from e where action='solve') as solved,
 (select count(*) from e where action='attempt' or action='answer') as attempts,
 (select count(*) from e where action in ('attempt','answer') and data->>'correct'='false') as errors,
 (select count(*) from e where action='hint') as hints,
 (select count(*) from firsts where data->>'correct'='true') as first_correct,
 exists(select 1 from e where action='help' and data->>'external'='true') as external_help,
 exists(select 1 from e where action='help' and data->>'external' in ('true','false')) as help_answered,
 exists(select 1 from e where action='guide' and at<=coalesce((select min(at) from e where action='first_clue'),'infinity'::timestamptz)) as guide_before,
 exists(select 1 from e where action='start_game' and at<=(select min(at) from e where action='first_clue')) as started_game,
 exists(select 1 from e where action='return_rules' and data->>'preserved'='true') as returned,
 exists(select 1 from e where action='resume' and data->>'preserved'='true') as resumed,
 (select data->>'target' from e where action='first_click' order by at limit 1) as first_click
 from s)
select to_jsonb(m) || jsonb_build_object('success',case
 when status<>'finished' then null
 when snippet='fernando' then coalesce(solved=3 and door_seconds between 0 and 1200,false)
 when snippet='ramon' then case when not help_answered then null else coalesce(started_game and access_seconds between 0 and 120 and not guide_before and not external_help,false) end
 when snippet='adolfo' then case when not help_answered then null else first_correct>=2 and not external_help end end)
 from m;
$$;
create or replace function public.arx_report(p_id uuid,p_token uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.arx_sessions; begin
 select * into s from public.arx_sessions where id=p_id and token=p_token;
 if not found then raise exception 'Sesión inválida'; end if;
 return jsonb_build_object('own',public.arx_metrics(s.id),
 'events',coalesce((select jsonb_agg(jsonb_build_object('at',at,'task',task,'action',action,'data',data) order by at,id) from public.arx_events where session_id=s.id),'[]'::jsonb),
 'comparison',coalesce((select jsonb_agg(public.arx_metrics(id)-'id'-'started_at'-'ended_at' order by started_at) from public.arx_sessions where snippet=s.snippet and version=s.version and role<>'ensayo'),'[]'::jsonb));
end; $$;
revoke execute on function public.arx_start(uuid,uuid,text,text,text),public.arx_event(uuid,uuid,uuid,int,text,jsonb),public.arx_report(uuid,uuid),public.arx_metrics(uuid) from public,anon,authenticated;
grant execute on function public.arx_start(uuid,uuid,text,text,text),public.arx_event(uuid,uuid,uuid,int,text,jsonb),public.arx_report(uuid,uuid) to anon,authenticated;
