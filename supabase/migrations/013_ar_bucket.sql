-- Public bucket for the life-size AR models (glTF binary), written only by tools/make-ar-models.js.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ar-models', 'ar-models', true, 5242880, array['model/gltf-binary'])
on conflict (id) do nothing;
