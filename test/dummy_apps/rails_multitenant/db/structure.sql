SET statement_timeout = 0;
SET search_path TO public;

CREATE SCHEMA public;

CREATE TABLE public.tenants (
    id bigint NOT NULL,
    subdomain character varying NOT NULL,
    PRIMARY KEY (id)
);
