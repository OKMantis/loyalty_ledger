SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: ledger_append_only(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ledger_append_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END $$;


--
-- Name: ledger_frozen_columns(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ledger_frozen_columns() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION '% rows are append-only except cached totals', TG_TABLE_NAME;
  END IF;
  IF to_jsonb(NEW) - '{balance,remaining,updated_at}'::text[]
     IS DISTINCT FROM to_jsonb(OLD) - '{balance,remaining,updated_at}'::text[] THEN
    RAISE EXCEPTION '% rows are append-only except cached totals', TG_TABLE_NAME;
  END IF;
  RETURN NEW;
END $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: accounts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.accounts (
    id bigint NOT NULL,
    member_ref character varying NOT NULL,
    unit character varying NOT NULL,
    balance bigint DEFAULT 0 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT accounts_balance_nonneg CHECK ((balance >= 0)),
    CONSTRAINT accounts_unit_check CHECK (((unit)::text = ANY ((ARRAY['points'::character varying, 'usd_cents'::character varying])::text[])))
);


--
-- Name: accounts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.accounts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: accounts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.accounts_id_seq OWNED BY public.accounts.id;


--
-- Name: ar_internal_metadata; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ar_internal_metadata (
    key character varying NOT NULL,
    value character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: batch_allocations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.batch_allocations (
    id bigint NOT NULL,
    ledger_entry_id bigint NOT NULL,
    batch_id bigint NOT NULL,
    amount bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT batch_allocations_amount_positive CHECK ((amount > 0))
);


--
-- Name: batch_allocations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.batch_allocations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: batch_allocations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.batch_allocations_id_seq OWNED BY public.batch_allocations.id;


--
-- Name: batches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.batches (
    id bigint NOT NULL,
    account_id bigint NOT NULL,
    earn_entry_id bigint NOT NULL,
    original bigint NOT NULL,
    remaining bigint NOT NULL,
    expires_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT batches_original_positive CHECK ((original > 0)),
    CONSTRAINT batches_remaining_range CHECK (((remaining >= 0) AND (remaining <= original)))
);


--
-- Name: batches_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.batches_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: batches_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.batches_id_seq OWNED BY public.batches.id;


--
-- Name: ledger_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ledger_entries (
    id bigint NOT NULL,
    account_id bigint NOT NULL,
    entry_type character varying NOT NULL,
    amount bigint NOT NULL,
    idempotency_key character varying NOT NULL,
    reference_id character varying,
    reversed_entry_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT ledger_entries_reversal_check CHECK ((((entry_type)::text = 'reverse'::text) = (reversed_entry_id IS NOT NULL))),
    CONSTRAINT ledger_entries_sign_check CHECK (((((entry_type)::text = 'earn'::text) AND (amount > 0)) OR (((entry_type)::text <> 'earn'::text) AND (amount < 0)))),
    CONSTRAINT ledger_entries_type_check CHECK (((entry_type)::text = ANY ((ARRAY['earn'::character varying, 'redeem'::character varying, 'expire'::character varying, 'reverse'::character varying])::text[])))
);


--
-- Name: ledger_entries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ledger_entries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ledger_entries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ledger_entries_id_seq OWNED BY public.ledger_entries.id;


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: accounts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounts ALTER COLUMN id SET DEFAULT nextval('public.accounts_id_seq'::regclass);


--
-- Name: batch_allocations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batch_allocations ALTER COLUMN id SET DEFAULT nextval('public.batch_allocations_id_seq'::regclass);


--
-- Name: batches id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batches ALTER COLUMN id SET DEFAULT nextval('public.batches_id_seq'::regclass);


--
-- Name: ledger_entries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ledger_entries ALTER COLUMN id SET DEFAULT nextval('public.ledger_entries_id_seq'::regclass);


--
-- Name: accounts accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounts
    ADD CONSTRAINT accounts_pkey PRIMARY KEY (id);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: batch_allocations batch_allocations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batch_allocations
    ADD CONSTRAINT batch_allocations_pkey PRIMARY KEY (id);


--
-- Name: batches batches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batches
    ADD CONSTRAINT batches_pkey PRIMARY KEY (id);


--
-- Name: ledger_entries ledger_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ledger_entries
    ADD CONSTRAINT ledger_entries_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: index_accounts_on_member_ref_and_unit; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounts_on_member_ref_and_unit ON public.accounts USING btree (member_ref, unit);


--
-- Name: index_batch_allocations_on_batch_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_batch_allocations_on_batch_id ON public.batch_allocations USING btree (batch_id);


--
-- Name: index_batch_allocations_on_ledger_entry_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_batch_allocations_on_ledger_entry_id ON public.batch_allocations USING btree (ledger_entry_id);


--
-- Name: index_batches_on_account_id_and_expires_at_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_batches_on_account_id_and_expires_at_and_id ON public.batches USING btree (account_id, expires_at, id);


--
-- Name: index_batches_on_earn_entry_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_batches_on_earn_entry_id ON public.batches USING btree (earn_entry_id);


--
-- Name: index_ledger_entries_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ledger_entries_on_account_id ON public.ledger_entries USING btree (account_id);


--
-- Name: index_ledger_entries_on_idempotency_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_ledger_entries_on_idempotency_key ON public.ledger_entries USING btree (idempotency_key);


--
-- Name: index_ledger_entries_on_reversed_entry_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ledger_entries_on_reversed_entry_id ON public.ledger_entries USING btree (reversed_entry_id);


--
-- Name: accounts accounts_frozen_columns; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER accounts_frozen_columns BEFORE DELETE OR UPDATE ON public.accounts FOR EACH ROW EXECUTE FUNCTION public.ledger_frozen_columns();


--
-- Name: batch_allocations batch_allocations_append_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER batch_allocations_append_only BEFORE DELETE OR UPDATE ON public.batch_allocations FOR EACH ROW EXECUTE FUNCTION public.ledger_append_only();


--
-- Name: batches batches_frozen_columns; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER batches_frozen_columns BEFORE DELETE OR UPDATE ON public.batches FOR EACH ROW EXECUTE FUNCTION public.ledger_frozen_columns();


--
-- Name: ledger_entries ledger_entries_append_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ledger_entries_append_only BEFORE DELETE OR UPDATE ON public.ledger_entries FOR EACH ROW EXECUTE FUNCTION public.ledger_append_only();


--
-- Name: batch_allocations fk_rails_17e8cded4d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batch_allocations
    ADD CONSTRAINT fk_rails_17e8cded4d FOREIGN KEY (ledger_entry_id) REFERENCES public.ledger_entries(id);


--
-- Name: batches fk_rails_198b892960; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batches
    ADD CONSTRAINT fk_rails_198b892960 FOREIGN KEY (account_id) REFERENCES public.accounts(id);


--
-- Name: batch_allocations fk_rails_50af93f40f; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batch_allocations
    ADD CONSTRAINT fk_rails_50af93f40f FOREIGN KEY (batch_id) REFERENCES public.batches(id);


--
-- Name: batches fk_rails_7d4082c50e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.batches
    ADD CONSTRAINT fk_rails_7d4082c50e FOREIGN KEY (earn_entry_id) REFERENCES public.ledger_entries(id);


--
-- Name: ledger_entries fk_rails_95dd992850; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ledger_entries
    ADD CONSTRAINT fk_rails_95dd992850 FOREIGN KEY (account_id) REFERENCES public.accounts(id);


--
-- Name: ledger_entries fk_rails_d282bf70aa; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ledger_entries
    ADD CONSTRAINT fk_rails_d282bf70aa FOREIGN KEY (reversed_entry_id) REFERENCES public.ledger_entries(id);


--
-- PostgreSQL database dump complete
--

SET search_path TO "$user", public;

INSERT INTO "schema_migrations" (version) VALUES
('20261215000005'),
('20261215000004'),
('20261215000003'),
('20261215000002'),
('20261215000001');

