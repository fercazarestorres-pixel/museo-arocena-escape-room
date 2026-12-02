create or replace function public.arx_adolfo_answer(p_id uuid,p_token uuid,p_event uuid,p_task int,p_option text,p_x int,p_y int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.arx_sessions; answer_ok boolean; zone_ok boolean; prior jsonb; begin
 select * into s from public.arx_sessions where id=p_id and token=p_token and snippet='adolfo' and version='v1.0.0';
 if not found then raise exception 'Sesión inválida'; end if;
 if p_task not between 1 and 3 or p_x not between 0 and 300 or p_y not between 0 and 400 or p_option not in ('cordero','ave','caballo','arriba','abajo','cordero_direccion','cabeza','pie','codo') then raise exception 'Respuesta inválida'; end if;
 select data into prior from public.arx_events where id=p_event and session_id=p_id and action='answer';
 if found then return prior; end if;
 answer_ok:=case p_task when 1 then p_option='cordero' when 2 then p_option='arriba' when 3 then p_option='pie' end;
 zone_ok:=case p_task when 1 then p_x between 187 and 270 and p_y between 118 and 173 when 2 then p_x between 40 and 83 and p_y between 25 and 82 when 3 then p_x between 166 and 207 and p_y between 325 and 352 end;
 prior:=jsonb_build_object('option',p_option,'x',p_x,'y',p_y,'answer_correct',answer_ok,'zone_correct',zone_ok,'correct',answer_ok and zone_ok);
 perform public.arx_event(p_id,p_token,p_event,p_task,'answer',prior);
 return prior;
end; $$;
revoke execute on function public.arx_adolfo_answer(uuid,uuid,uuid,int,text,int,int) from public,anon,authenticated;
grant execute on function public.arx_adolfo_answer(uuid,uuid,uuid,int,text,int,int) to anon,authenticated;
create or replace function public.arx_peer_comparison(p_snippet text) returns jsonb
language sql stable security definer set search_path='' as $$
 with selected as (
 select row_number() over(order by s.started_at,s.id) as n,public.arx_metrics(s.id) as m
 from public.arx_sessions s where s.snippet=p_snippet and p_snippet in ('ramon','adolfo') and s.version='v1.0.0' and s.status in ('finished','abandoned')
 and (case when p_snippet='ramon' then s.role<>'ensayo' else s.role='ensayo' end)
 ) select coalesce(jsonb_agg(jsonb_build_object('session','Sesión '||n,'role',m->>'role','status',m->>'status','elapsed',(m->>'elapsed')::int,'access_seconds',(m->>'access_seconds')::numeric,'first_correct',(m->>'first_correct')::int,'attempts',(m->>'attempts')::int,'errors',(m->>'errors')::int,'first_click',m->>'first_click','returned',(m->>'returned')::boolean,'resumed',(m->>'resumed')::boolean,'external_help',(m->>'external_help')::boolean,'guide_before',(m->>'guide_before')::boolean,'success',(m->>'success')::boolean) order by n),'[]'::jsonb) from selected;
$$;
revoke execute on function public.arx_peer_comparison(text) from public,anon,authenticated;
grant execute on function public.arx_peer_comparison(text) to anon,authenticated;