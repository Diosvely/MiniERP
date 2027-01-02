-- =====================================================================
-- erp.tax_carry_items · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0161_tax_year_end   →   la vigente es la de 0161_tax_year_end
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.tax_carry_items(p_company uuid, p_tax_type text, p_year integer, p_quarter integer)
 RETURNS TABLE(year integer, quarter integer, amount numeric, pending numeric, expires_on date, expired boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  s record; v_left numeric; v_use numeric; i int; v_pass int; n int := 0;
  v_y int[] := '{}'; v_q int[] := '{}'; v_a numeric[] := '{}'; v_p numeric[] := '{}';
begin
  for s in select t.year::int as y, t.quarter::int as q, t.carry_applied, t.final_result, t.outcome from erp.tax_settlements t
           where t.company_id = p_company and t.tax_type = p_tax_type and t.status = 'posted' and (t.year, t.quarter) < (p_year, p_quarter)
           order by t.year, t.quarter loop
    v_left := s.carry_applied;
    for v_pass in 0..1 loop   -- lo registrado antes de la 0161 pudo usar cuotas caducadas: solo si no queda otra cosa
      for i in 1..n loop
        if v_left > 0 and v_p[i] > 0 and ((s.y * 4 + s.q) - (v_y[i] * 4 + v_q[i]) > 16) = (v_pass = 1) then
          v_use := least(v_left, v_p[i]); v_p[i] := v_p[i] - v_use; v_left := v_left - v_use;
        end if;
      end loop;
    end loop;
    if s.outcome = 'carry_forward' then
      n := n + 1; v_y[n] := s.y; v_q[n] := s.q; v_a[n] := -s.final_result; v_p[n] := -s.final_result;
    end if;
  end loop;
  return query select v_y[k], v_q[k], v_a[k], v_p[k],
      -- el último día de plazo: el 20, y en el cuarto trimestre el 30 (303) o el 31 (420)
      (erp.quarter_end(v_y[k], v_q[k]) + case when v_q[k] < 4 then 20 when p_tax_type = 'VAT' then 30 else 31 end + interval '4 years')::date,
      (p_year * 4 + p_quarter) - (v_y[k] * 4 + v_q[k]) > 16
    from generate_series(1, n) k where v_p[k] > 0 order by k;
end $function$
;
