-- Pega todo esto en Supabase > SQL Editor > New query > Run

create table profiles (
  id uuid primary key references auth.users on delete cascade,
  nombre text not null default '',
  is_admin boolean not null default false
);
create table config (id int primary key, llave text, titular text);
create table trainings (
  id uuid primary key default gen_random_uuid(),
  titulo text not null, inicio timestamptz not null, cierre timestamptz not null,
  lugar text, maps text, precio int not null default 0, cupo int not null default 0, pdf_path text
);
create table rsvps (
  id uuid primary key default gen_random_uuid(),
  training_id uuid not null references trainings on delete cascade,
  user_id uuid not null references profiles on delete cascade,
  metodo text not null default 'efectivo' check (metodo in ('efectivo','llave')),
  pago text not null default 'pendiente' check (pago in ('pendiente','reportado','recibido')),
  created_at timestamptz not null default now(),
  unique (training_id, user_id)
);

create view training_counts as select training_id, count(*) as total from rsvps group by training_id;
grant select on training_counts to authenticated;

create function is_admin() returns boolean language sql security definer stable set search_path = public as
$$ select coalesce((select is_admin from profiles where id = auth.uid()), false) $$;

-- El PRIMER usuario que se registre queda como entrenador (administrador)
create function handle_new_user() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, nombre, is_admin)
  values (new.id, coalesce(new.raw_user_meta_data->>'nombre',''), not exists (select 1 from profiles));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function handle_new_user();

alter table profiles enable row level security;
alter table config enable row level security;
alter table trainings enable row level security;
alter table rsvps enable row level security;

create policy "perfil propio o admin" on profiles for select to authenticated using (id = auth.uid() or is_admin());
create policy "config lectura" on config for select to authenticated using (true);
create policy "config admin" on config for all to authenticated using (is_admin()) with check (is_admin());
create policy "entrenos lectura" on trainings for select to authenticated using (true);
create policy "entrenos admin" on trainings for all to authenticated using (is_admin()) with check (is_admin());

create policy "ver inscripciones" on rsvps for select to authenticated using (user_id = auth.uid() or is_admin());
-- Cierre y cupo se validan en el servidor, no solo en la pantalla
create policy "inscribirse" on rsvps for insert to authenticated with check (
  user_id = auth.uid() and pago = 'pendiente'
  and exists (select 1 from trainings t where t.id = training_id and t.cierre > now()
    and (t.cupo = 0 or t.cupo > coalesce((select total from training_counts c where c.training_id = t.id), 0)))
);
create policy "reportar pago" on rsvps for update to authenticated
  using (user_id = auth.uid() and pago <> 'recibido') with check (user_id = auth.uid() and pago in ('pendiente','reportado'));
create policy "cancelar" on rsvps for delete to authenticated using (
  user_id = auth.uid() and exists (select 1 from trainings t where t.id = training_id and t.cierre > now()));
create policy "admin gestiona inscripciones" on rsvps for all to authenticated using (is_admin()) with check (is_admin());

-- Carpeta para los mapas en PDF
insert into storage.buckets (id, name, public) values ('mapas','mapas',true) on conflict do nothing;
create policy "mapas lectura" on storage.objects for select using (bucket_id = 'mapas');
create policy "mapas admin" on storage.objects for all to authenticated
  using (bucket_id = 'mapas' and is_admin()) with check (bucket_id = 'mapas' and is_admin());
