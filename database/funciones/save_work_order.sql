-- =====================================================================
-- erp.save_work_order · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_work_order(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_start date := nullif(p->>'start_date', '')::date;
  v_old erp.work_orders; v_partner uuid; v_center erp.cost_centers; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z-]{1,12}$' then raise exception 'Order code: up to 12 letters, digits or hyphens'; end if;
  if nullif(btrim(p->>'description'), '') is null then raise exception 'Describe the order'; end if;
  -- NRV 14.ª: con derecho de cobro por lo hecho, el ingreso va por grado de avance y no hay producción en curso
  if coalesce((p->>'progress_billing')::boolean, false) then
    raise exception 'With a right to payment for the work done, revenue goes by stage of completion (NRV 14) and there is no work in progress: not in this version. Here the customer pays on delivery.';
  end if;
  if v_start is null then raise exception 'Choose the start date of the order'; end if;
  if (p->>'price') is not null and (p->>'price')::numeric < 0 then raise exception 'The price cannot be negative'; end if;
  select * into v_old from erp.work_orders where company_id = v_company and code = v_code;
  if found and v_old.status <> 'open' then raise exception 'Order % is already closed: it cannot change', v_code; end if;
  if nullif(btrim(p->>'partner'), '') is not null then
    select id into v_partner from erp.business_partners where company_id = v_company
      and (id::text = btrim(p->>'partner') or name = btrim(p->>'partner'));
    if v_partner is null then raise exception 'Unknown customer: %', p->>'partner'; end if;
  end if;
  if nullif(btrim(p->>'center'), '') is not null then
    select * into v_center from erp.cost_centers where company_id = v_company and code = upper(btrim(p->>'center'));
    if not found or v_center.kind <> 'production' then raise exception 'The order is made in a production centre'; end if;
  else
    select * into v_center from erp.cost_centers where company_id = v_company and kind = 'production' order by sort, code limit 1;
  end if;
  insert into erp.work_orders (company_id, code, description, description_en, partner_id, center_id, price, start_date)
  values (v_company, v_code, btrim(p->>'description'), nullif(btrim(p->>'description_en'), ''), v_partner, v_center.id,
          round(nullif(p->>'price', '')::numeric, 2), v_start)
  on conflict (company_id, code) do update set description = excluded.description, description_en = excluded.description_en,
    partner_id = excluded.partner_id, center_id = excluded.center_id, price = excluded.price, start_date = excluded.start_date
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $function$
;
