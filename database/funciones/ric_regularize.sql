-- =====================================================================
-- erp.ric_regularize · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_regularize(p_allocation uuid, p_date date, p_late_rate numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.ric_allocations; s jsonb; x jsonb; v_entry uuid; v_lines jsonb;
begin
  select * into a from erp.ric_allocations where id = p_allocation;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || a.company_id));
  select q into s from jsonb_array_elements(erp.ric_status(a.company_id, p_date, false, '{}', p_late_rate)->'allocations') q where q->>'id' = a.id::text;
  x := s->'regularize';
  if x is null or x = 'null'::jsonb then raise exception 'There is nothing to regularise in the RIC of % on that date', a.year; end if;
  perform erp.open_year_of(a.company_id, p_date);
  select jsonb_agg(erp.equity_line(erp.adjust_account(a.company_id, l->>'account', case l->>'account' when '633' then 'Ajustes negativos en la imposición sobre beneficios' when '669' then 'Otros gastos financieros (intereses de demora)'
           when '4752' then 'Hacienda Pública, acreedora por impuesto sobre sociedades' when '113' then 'Reservas voluntarias' else 'Reserva para inversiones en Canarias' end), (l->>'debit')::numeric, (l->>'credit')::numeric) order by n) into v_lines
  from jsonb_array_elements(x->'lines') with ordinality q(l, n);
  v_entry := erp.equity_entry(a.company_id, p_date, 'Regularización de la RIC de ' || a.year || ' (cuota e intereses de demora)', 'RIC ' || a.year, v_lines);
  insert into erp.ric_regularizations (company_id, allocation_id, reg_date, amount, quota, interest, entry_id) values (a.company_id, a.id, p_date, (x->>'amount')::numeric, (x->>'quota')::numeric, (x->>'interest')::numeric, v_entry);
  return x || jsonb_build_object('entry_no', (select e.entry_no from erp.journal_entries e where e.id = v_entry));
end $function$
;
