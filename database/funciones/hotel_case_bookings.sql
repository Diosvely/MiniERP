-- =====================================================================
-- erp.hotel_case_bookings · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_case_bookings(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m int; f date; v_cut date; b record; r record; c int; v_cohorts int; v_len int; v_off int; v_rooms int; v_in date; v_out date; v_seg text; v_total int; v_need int; v_bucket int; v_full int; v_rem int; v_deps numeric; v_nights numeric; v_acc numeric; v_n int;
begin
  insert into erp.booking_curves (company_id, segment, days_before, pct) values (e, 'tour_operator', 16, 100), (e, 'direct', 16, 70), (e, 'online_agency', 16, 40),
    (e, 'tour_operator', 0, 100), (e, 'direct', 0, 100), (e, 'online_agency', 0, 100) on conflict do nothing;
  insert into erp.stay_policies (company_id) values (e) on conflict do nothing;
  create temp table if not exists tmp_bookings (id serial, src uuid, segment text, rooms int, check_in date, check_out date, k int, bucket int, booked date, deposit numeric) on commit drop;
  for m in 1..12 loop
    f := make_date(2026, m, 1); v_cut := (f - interval '1 month')::date + 14;
    -- ya partido (o el mes no está): nada que hacer
    continue when not exists (select 1 from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-1$') and s.check_out - s.check_in > 7);
    delete from tmp_bookings where true;
    for b in select s.* from erp.stays s where s.company_id = e and s.check_in = f and s.status = 'invoiced' and s.code ~ ('^(TO|OTA|DIR)-' || to_char(f, 'YYMM') || '-[12]$') order by s.code loop
      v_cohorts := least(b.rooms, case b.segment when 'direct' then 3 else 2 end); v_len := case b.segment when 'tour_operator' then 7 when 'direct' then 6 else 4 end;
      for c in 0..v_cohorts - 1 loop
        v_rooms := b.rooms / v_cohorts + case when c < b.rooms % v_cohorts then 1 else 0 end; v_off := c * case b.segment when 'tour_operator' then 3 else 2 end;
        v_in := b.check_in;
        while v_in < b.check_out loop
          v_out := least(b.check_out, v_in + case when v_in = b.check_in and v_off > 0 then v_off else v_len end);
          insert into tmp_bookings (src, segment, rooms, check_in, check_out) values (b.id, b.segment, v_rooms, v_in, v_out);
          v_in := v_out;
        end loop;
      end loop;
    end loop;
    -- el orden en que se reservó: antes lo que llega antes, mezclado para que no sea una regla exacta
    update tmp_bookings set k = (check_in - f) + (id * 7) % 20 where true;
    foreach v_seg in array array['tour_operator', 'direct', 'online_agency'] loop
      select sum(t.rooms * (t.check_out - t.check_in)) into v_total from tmp_bookings t where t.segment = v_seg;
      -- 1 = reservado antes de la última semana; 2 = en la última semana (el ritmo); lo que queda, después de la fecha de corte
      for v_bucket in 1..2 loop
        v_need := case v_seg when 'tour_operator' then case v_bucket when 1 then v_total else 0 end
                    when 'direct' then case v_bucket when 1 then round(v_total * 0.70) - round(v_total * 60 / 897.0) else round(v_total * 60 / 897.0) end
                    else case v_bucket when 1 then round(v_total * 0.40) - round(v_total * 45 / 449.0) else round(v_total * 45 / 449.0) end end;
        for r in select t.* from tmp_bookings t where t.segment = v_seg and t.bucket is null order by t.k, t.id loop
          exit when v_need = 0;
          v_n := r.check_out - r.check_in;
          if r.rooms * v_n <= v_need then
            update tmp_bookings set bucket = v_bucket where id = r.id; v_need := v_need - r.rooms * v_n;
          else
            -- la fila que cruza el corte se parte: primero habitaciones enteras; las noches que falten, de una habitación
            v_full := v_need / v_n; v_rem := v_need % v_n;
            if v_full > 0 then insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, v_full, r.check_in, r.check_out, r.k, v_bucket); end if;
            if v_rem > 0 then
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k, bucket) values (r.src, v_seg, 1, r.check_in, r.check_in + v_rem, r.k, v_bucket);
              insert into tmp_bookings (src, segment, rooms, check_in, check_out, k) values (r.src, v_seg, 1, r.check_in + v_rem, r.check_out, r.k);
            end if;
            v_full := r.rooms - v_full - case when v_rem > 0 then 1 else 0 end;
            if v_full > 0 then update tmp_bookings set rooms = v_full where id = r.id; else delete from tmp_bookings where id = r.id; end if;
            v_need := 0;
          end if;
        end loop;
      end loop;
    end loop;
    update tmp_bookings set booked = case when bucket = 1 then least(v_cut - 8, check_in - case segment when 'tour_operator' then 110 + k % 20 when 'direct' then 45 + k % 30 else 25 + k % 15 end)
      when bucket = 2 then v_cut - 7 + id % 7 else greatest(v_cut, check_in - case segment when 'direct' then 4 + k % 10 else 1 + k % 8 end) end, deposit = 0 where true;
    -- el depósito del bloque, entre las directas que ya estaban reservadas cuando se cobró
    for b in select s.id, s.deposit from erp.stays s where s.id in (select t.src from tmp_bookings t) and s.deposit > 0 loop
      select sum(t.rooms * (t.check_out - t.check_in)), max(t.id) into v_nights, v_n from tmp_bookings t where t.src = b.id and t.bucket is not null;
      update tmp_bookings t set deposit = round(b.deposit * t.rooms * (t.check_out - t.check_in) / v_nights, 2) where t.src = b.id and t.bucket is not null;
      select sum(t.deposit) into v_acc from tmp_bookings t where t.src = b.id;
      update tmp_bookings t set deposit = t.deposit + b.deposit - v_acc where t.id = v_n;
    end loop;
    -- la primera fila de cada bloque conserva su código; las demás llevan un número detrás
    for r in select t.*, row_number() over (partition by t.src order by (t.deposit > 0) desc, t.check_in, t.id) as pos from tmp_bookings t order by t.src, pos desc loop
      if r.pos = 1 then
        update erp.stays set rooms = r.rooms, check_in = r.check_in, check_out = r.check_out, booked_on = r.booked, deposit = r.deposit where id = r.src;
      else
        insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit, deposit_date, deposit_entry_id, deposit_invoice_id, status, invoice_id, applied_payment_id, booked_on, created_by)
        select s.company_id, s.code || '/' || lpad(r.pos::text, 2, '0'), s.segment, s.bundle_id, s.partner_id, r.check_in, r.check_out, r.rooms, s.price, s.tax_code, r.deposit,
               case when r.deposit > 0 then s.deposit_date end, case when r.deposit > 0 then s.deposit_entry_id end, case when r.deposit > 0 then s.deposit_invoice_id end, s.status, s.invoice_id, s.applied_payment_id, r.booked, s.created_by
        from erp.stays s where s.id = r.src;
      end if;
    end loop;
  end loop;
  -- las que no se parten (los que no se presentaron, la que cruza enero y las de fin de enero)
  update erp.stays set booked_on = check_in - 20 where company_id = e and code in ('NS-2601-1', 'NS-2601-2', 'DIR-2601-2', 'DIR-2601-3') and (booked_on is null or booked_on = check_in);
  update erp.stays set booked_on = least(coalesce(deposit_date, check_in), check_in) where company_id = e and booked_on is null;
  -- v1.8.0 · el contrato de cupo de julio (ningún asiento)
  if not exists (select 1 from erp.allotment_contracts c where c.company_id = e) then
    insert into erp.allotment_contracts (company_id, partner_id, code, start_date, end_date, rooms, release_days, note)
    select e, bp.id, 'CUPO-2607', date '2026-07-01', date '2026-07-31', 45, 14, 'Contrato de verano (ficticio)' from erp.business_partners bp where bp.company_id = e and bp.partner_type = 'customer' and bp.vat_registration_no = 'B38221008';
    insert into erp.allotment_lines (contract_id, company_id, bundle_id, price)
    select c.id, e, u.id, 180 from erp.allotment_contracts c join erp.bundles u on u.company_id = e and u.code = 'TI' where c.company_id = e and c.code = 'CUPO-2607' on conflict do nothing;
  end if;
end $function$
;
