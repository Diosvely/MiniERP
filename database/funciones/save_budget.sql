-- =====================================================================
-- erp.save_budget · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_budget(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budgets; c jsonb; v_prod uuid; v_month int;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  if b.status = 'approved' then raise exception 'This budget is approved: return it to draft to change it'; end if;
  if p ? 'sales' then
    delete from erp.budget_sales where budget_id = b.id;
    for c in select * from jsonb_array_elements(p->'sales') loop
      v_month := (c->>'month')::int;
      if v_month is null or v_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', c->>'month'; end if;
      select id into v_prod from erp.cost_products where company_id = b.company_id and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      if coalesce((c->>'boxes')::numeric, 0) < 0 or coalesce((c->>'price')::numeric, 0) < 0 then
        raise exception 'Boxes and prices cannot be negative (%, month %)', c->>'product', v_month;
      end if;
      insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
      values (b.id, b.company_id, v_month, v_prod, coalesce((c->>'boxes')::numeric, 0), coalesce((c->>'price')::numeric, 0))
      on conflict (budget_id, month, product_id) do update set boxes = excluded.boxes, price = excluded.price;
    end loop;
  end if;
  if p ? 'fixed' then
    delete from erp.budget_fixed where budget_id = b.id;
    for c in select * from jsonb_array_elements(p->'fixed') loop
      v_month := (c->>'month')::int;
      if v_month is null or v_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', c->>'month'; end if;
      if c->>'scope' not in ('factory', 'admin') then raise exception 'Choose factory or administration (not %)', c->>'scope'; end if;
      if btrim(c->>'account') !~ '^6[0-9]{0,7}$' then raise exception 'An expense account starts with 6 (not %)', c->>'account'; end if;
      insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
      values (b.id, b.company_id, v_month, c->>'scope', btrim(c->>'account'), round(coalesce((c->>'amount')::numeric, 0), 2))
      on conflict (budget_id, month, scope, account) do update set amount = excluded.amount;
    end loop;
  end if;
  return b.id;
end $function$
;
