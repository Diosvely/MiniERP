-- =====================================================================
-- erp.irpf_quota · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_quota(pr erp.irpf_params, e erp.employees, p_retrib numeric, p_ss numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_kids int := least(e.descendants, 2);
  v_excl numeric; v_net numeric; v_red numeric := 0; v_base numeric; t jsonb;
  v_desc numeric := 0; v_u3 numeric; v_asc numeric; v_dis numeric; v_min numeric; i int;
  v_sb numeric; v_sm numeric; v_qs numeric; v_l43 numeric; v_quota numeric;
  v_large numeric := case when e.descendants > 2 then 600 else 0 end;   -- v0.79.0 · AF-90: más de dos descendientes (art. 83.3 RIRPF)
begin
  -- límite excluyente de su situación (situación 1 sin hijos no existe: se usa la 3)
  v_excl := coalesce((pr.exclusion->(e.family_situation::text)->>v_kids)::numeric, (pr.exclusion->'3'->>v_kids)::numeric);
  -- rendimiento neto y reducción por rendimientos del trabajo (sobre el rendimiento neto antes de los 2.000)
  v_net := p_retrib - p_ss;
  for t in select x from jsonb_array_elements(pr.reduction) x loop
    if v_net <= (t->>'upto')::numeric then
      v_red := round((t->>'amount')::numeric - (t->>'coef')::numeric * (v_net - (t->>'from')::numeric), 2);
      exit;
    end if;
  end loop;
  v_red := greatest(v_red, 0);
  v_base := greatest(v_net - pr.other_expenses - v_red - v_large, 0);
  -- mínimo personal y familiar (a la mitad salvo que se computen por entero)
  for i in 1..e.descendants loop v_desc := v_desc + pr.descendant_mins[least(i, array_length(pr.descendant_mins, 1))]; end loop;
  v_u3 := e.descendants_under3 * pr.under3_min;
  if not e.descendants_full then v_desc := v_desc / 2; v_u3 := v_u3 / 2; end if;
  v_asc := e.ascendants * pr.ascendant_min + e.ascendants_over75 * pr.ascendant75_min;
  if not e.ascendants_full then v_asc := v_asc / 2; end if;
  v_dis := case e.disability when 65 then pr.disability65_min when 33 then pr.disability_min else 0 end;
  v_min := pr.personal_min + v_desc + v_u3 + v_asc + v_dis;
  -- cuota = escala(base) − escala(mínimo), con mínimo 0; y el límite del 43 % hasta 35.200
  v_sb := erp.irpf_scale(pr.scale, v_base);
  v_sm := erp.irpf_scale(pr.scale, v_min);
  v_qs := greatest(v_sb - v_sm, 0);
  if p_retrib <= pr.limit_threshold then v_l43 := round(greatest(p_retrib - v_excl, 0) * pr.limit_pct / 100, 2); end if;
  v_quota := case when p_retrib <= v_excl then 0 when v_l43 is not null then least(v_qs, v_l43) else v_qs end;
  return jsonb_build_object('retrib', p_retrib, 'ss', p_ss, 'net_income', v_net, 'reduction', v_red, 'other_expenses', pr.other_expenses, 'large_family', v_large,
    'base', v_base, 'min', jsonb_build_object('personal', pr.personal_min, 'descendants', v_desc, 'under3', v_u3, 'ascendants', v_asc,
    'disability', v_dis, 'total', v_min), 'scale_base', v_sb, 'scale_min', v_sm, 'quota_scale', v_qs, 'exclusion_limit', v_excl,
    'below_limit', p_retrib <= v_excl, 'limit43', v_l43, 'limit43_applies', v_l43 is not null and v_l43 < v_qs and p_retrib > v_excl,
    'quota', v_quota);
end $function$
;
