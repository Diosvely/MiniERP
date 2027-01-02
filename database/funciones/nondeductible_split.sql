-- =====================================================================
-- erp.nondeductible_split · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0162_pro_rata_cost   →   la vigente es la de 0162_pro_rata_cost
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.nondeductible_split(p_work jsonb, p_code text, p_amount numeric, p_whole boolean)
 RETURNS TABLE(gl_account_id uuid, share numeric)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with w as (select x.n, x.gl_account_id, x.sign * x.amount as amt, coalesce(x.adv, false) as adv
             from jsonb_to_recordset(p_work) as x(n int, gl_account_id uuid, tax_code text, sign int, amount numeric, adv boolean) where x.tax_code = p_code),
  c as (select w.*, sum(w.amt) over (order by w.n) as cum, sum(w.amt) over () as tot, row_number() over (order by w.n) as rn
        from w where not w.adv or not exists (select 1 from w z where not z.adv)),
  s as (select c.n, c.gl_account_id, case when p_whole or c.tot = 0 then case when c.rn = 1 then p_amount else 0 end
                                          else round(p_amount * c.cum / c.tot, 2) - round(p_amount * (c.cum - c.amt) / c.tot, 2) end as share from c)
  select s.gl_account_id, sum(s.share) from s group by s.gl_account_id having sum(s.share) <> 0 order by min(s.n);
$function$
;
