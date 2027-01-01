SET statement_timeout = 0;
SET search_path TO public;

CREATE SCHEMA public;

CREATE TABLE public.jobs (
    id bigint NOT NULL,
    queue character varying NOT NULL,
    PRIMARY KEY (id)
);
