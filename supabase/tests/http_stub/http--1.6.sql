create type http_response as (status integer, content_type varchar, headers jsonb, content varchar);
create function http_get(uri varchar) returns http_response language sql as $$ select 200, 'application/json'::varchar, '{}'::jsonb, '{}'::varchar $$;
create function http_post(uri varchar, content varchar, content_type varchar) returns http_response language sql as $$ select 200, 'application/json'::varchar, '{}'::jsonb, '{}'::varchar $$;
create function http_set_curlopt(curlopt varchar, value varchar) returns boolean language sql as $$ select true $$;
create function urlencode(data jsonb) returns text language sql as $$ select '' $$;
create function urlencode(string varchar) returns text language sql as $$ select $1 $$;
