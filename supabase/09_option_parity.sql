-- 09 · Option prices: make the database read service options exactly like the website (v8, Phase 0)
-- Run once after 05 (any time). Safe to run again.
--
-- Bug fixed: the website numbers option groups by the lines that ARE groups ("Group: A | B +5"), but opt_price and
-- opt_labels counted every line. A service whose options had a blank line, a note line without ":", a line like
-- "Empty:" or ":x | y" before a real group got the wrong option charged, or the order failed with
-- "That option is no longer available". Found by source/tests/options-parity.test.js.
-- For services where every line is a group (the normal case) nothing changes.

-- Same rules as parseOptions() in source/assets/js/render.js: a group needs a name before the first ":" (the ":"
-- may not be the first character) and at least one non-empty choice.
create or replace function public.opt_parse(p_line text) returns table(grp text, idx int, label text, kind text, amt numeric)
language plpgsql immutable as $$
declare g text; parts text[]; p text; i int := 0; m text[];
begin
  if position(':' in coalesce(p_line,'')) <= 1 then return; end if;
  g := trim(split_part(p_line, ':', 1)); parts := string_to_array(substr(p_line, position(':' in p_line) + 1), '|');
  foreach p in array parts loop
    p := trim(p); if p = '' then continue; end if;
    m := regexp_match(p, '^(.*?)\s*(?:\+\s*\$?(\d+(?:\.\d+)?)(%)?|[xX×]\s*(\d+(?:\.\d+)?))\s*$');
    grp := g; idx := i; i := i + 1;
    if m is null then label := p; kind := 'add'; amt := 0;
    elsif m[4] is not null then label := trim(m[1]); kind := 'mult'; amt := m[4]::numeric;
    elsif m[3] = '%' then label := trim(m[1]); kind := 'pct'; amt := m[2]::numeric;
    else label := trim(m[1]); kind := 'add'; amt := m[2]::numeric; end if;
    return next;
  end loop;
end $$;

-- p_picks = the chosen labels, one per option GROUP in order (lines that are not groups are skipped, like the website)
create or replace function public.opt_price(p_base numeric, p_opts jsonb, p_picks jsonb) returns numeric
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; add_sum numeric := 0; mult numeric := 1; pct numeric := 0; found_pick boolean; is_group boolean;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return p_base; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end; found_pick := false; is_group := false;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if (pick is null and r.idx = 0) or r.label = pick then
        found_pick := true;
        if r.kind = 'add' then add_sum := add_sum + r.amt; elsif r.kind = 'pct' then pct := pct + r.amt; else mult := mult * r.amt; end if;
        exit;
      end if;
    end loop;
    if not is_group then continue; end if;
    if pick is not null and not found_pick then raise exception 'That option is no longer available. Please refresh the page'; end if;
    gi := gi + 1;
  end loop;
  return round((p_base * mult + add_sum) * (1 + pct / 100.0), 2);
end $$;

create or replace function public.opt_labels(p_opts jsonb, p_picks jsonb) returns text
language plpgsql stable set search_path = public as $$
declare ln jsonb; gi int := 0; pick text; r record; o text[] := '{}'; is_group boolean;
begin
  if p_opts is null or jsonb_typeof(p_opts) <> 'array' then return null; end if;
  for ln in select * from jsonb_array_elements(p_opts) loop
    pick := case when jsonb_typeof(p_picks) = 'array' then p_picks->>gi end; is_group := false;
    for r in select * from public.opt_parse(ln #>> '{}') order by idx loop
      is_group := true;
      if (pick is null and r.idx = 0) or r.label = pick then o := o || (r.grp || ': ' || r.label); exit; end if;
    end loop;
    if is_group then gi := gi + 1; end if;
  end loop;
  return nullif(array_to_string(o, ' · '), '');
end $$;

select 'Option prices now match the website' as result;
