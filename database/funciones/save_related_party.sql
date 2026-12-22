-- =====================================================================
-- erp.save_related_party · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_related_party(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_co uuid := (p->>'company_id')::uuid; v_partner uuid := nullif(p->>'partner_id', '')::uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_co) then raise exception 'Choose the related party'; end if;
  if coalesce(p->>'relation', '') not in ('shareholder', 'shareholder_company', 'director', 'family', 'group') then raise exception 'Choose the relation with the company'; end if;
  insert into erp.related_parties (company_id, partner_id, relation, notes) values (v_co, v_partner, p->>'relation', nullif(btrim(coalesce(p->>'notes', '')), ''))
  on conflict (company_id, partner_id) do update set relation = excluded.relation, notes = coalesce(excluded.notes, erp.related_parties.notes);
end $function$
;
