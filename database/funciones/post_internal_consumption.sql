-- =====================================================================
-- erp.post_internal_consumption · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_internal_consumption(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_src erp.gl_accounts; v_fy erp.fiscal_years; x record; d erp.departments; v_acc uuid;
  v_entry uuid; v_id uuid; v_n int := 0; v_tot numeric := 0; v_no int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  select * into v_src from erp.gl_accounts where company_id = v_company and account_no = btrim(p->>'source_account_no');
  if v_src.id is null or v_src.account_type <> 'posting' or v_src.account_no !~ '^60' then
    raise exception 'Choose the purchases account of the kitchen (60)';
  end if;
  if jsonb_typeof(p->'lines') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write at least one consumption'; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy.id, v_date, 'Consumo interno de cocina: comidas de personal e invitaciones') returning id into v_entry;
  insert into erp.internal_consumptions (company_id, consumption_date, source_account_id, total, entry_id)
  values (v_company, v_date, v_src.id, 0.01, v_entry) returning id into v_id;
  for x in select l from jsonb_array_elements(p->'lines') l loop
    select * into d from erp.departments where company_id = v_company and (code = upper(btrim(x.l->>'department')) or id::text = btrim(x.l->>'department'));
    if d.id is null then raise exception 'Unknown department: %', x.l->>'department'; end if;
    if coalesce(x.l->>'kind', '') not in ('staff_meals', 'invitations') then raise exception 'Invalid consumption: %', x.l->>'kind'; end if;
    if nullif(btrim(x.l->>'amount'), '') is null or (x.l->>'amount')::numeric <= 0 then raise exception 'Every consumption must be greater than zero'; end if;
    v_acc := case x.l->>'kind' when 'staff_meals' then erp.department_account(v_company, d.id, '649', 'Comidas de personal', 'Comidas de personal%')
                               else erp.department_account(v_company, d.id, '627', 'Invitaciones a clientes', 'Invitaciones%') end;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_acc, round((x.l->>'amount')::numeric, 2), 0,
            case x.l->>'kind' when 'staff_meals' then 'Comidas de personal · ' else 'Invitaciones a clientes · ' end || d.name);
    insert into erp.internal_consumption_lines (consumption_id, company_id, line_no, department_id, kind, account_id, amount)
    values (v_id, v_company, v_n, d.id, x.l->>'kind', v_acc, round((x.l->>'amount')::numeric, 2));
    v_tot := v_tot + round((x.l->>'amount')::numeric, 2);
  end loop;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
  values (v_entry, v_company, v_n + 1, v_src.id, 0, v_tot, 'Sale de la cocina al coste');
  v_no := erp.post_entry(v_entry);
  update erp.internal_consumptions set total = v_tot where id = v_id;
  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'total', v_tot);
end $function$
;
