-- ============================================================
-- Islamic Relief GFD-Digital Hub — Database Schema
-- Run this in your Supabase project: SQL Editor → New Query
-- ============================================================

-- ── Business Units (reference table) ──────────────────────
CREATE TABLE IF NOT EXISTS business_units (
  id           TEXT PRIMARY KEY,              -- 'irw', 'sg', 'fr', etc.
  label        TEXT NOT NULL,                 -- 'IRW', 'Singapore', etc.
  full_name    TEXT NOT NULL,
  flag         TEXT,
  currency     TEXT,
  active       BOOLEAN DEFAULT true,
  created_at   TIMESTAMPTZ DEFAULT NOW()
);

-- Pre-populate business units
INSERT INTO business_units (id, label, full_name, flag, currency) VALUES
  ('irw', 'IRW',       'Islamic Relief Worldwide', '🌍', '£'  ),
  ('sg',  'Singapore', 'IR Singapore',             '🇸🇬', 'S$' ),
  ('fr',  'France',    'IR France',                '🇫🇷', '€'  ),
  ('id',  'Indonesia', 'IR Indonesia',             '🇮🇩', 'Rp' ),
  ('my',  'Malaysia',  'IR Malaysia',              '🇲🇾', 'RM' ),
  ('jp',  'Japan',     'IR Japan',                 '🇯🇵', '¥'  ),
  ('mu',  'Mauritius', 'IR Mauritius',             '🇲🇺', 'Rs' ),
  ('pk',  'Pakistan',  'IR Pakistan',              '🇵🇰', 'PKR'),
  ('no',  'Norway',    'IR Norway',                '🇳🇴', 'NOK'),
  ('es',  'Spain',     'IR Spain',                 '🇪🇸', '€'  ),
  ('it',  'Italy',     'IR Italy',                 '🇮🇹', '€'  ),
  ('ie',  'Ireland',   'IR Ireland',               '🇮🇪', '€'  )
ON CONFLICT (id) DO NOTHING;

-- ── Monthly KPI Snapshots ──────────────────────────────────
-- One row per BU per month. Upserted from the KPI entry form.
CREATE TABLE IF NOT EXISTS kpi_monthly (
  id                  UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  bu_id               TEXT NOT NULL REFERENCES business_units(id),
  period_year         INTEGER NOT NULL,
  period_month        INTEGER NOT NULL CHECK (period_month BETWEEN 1 AND 12),

  -- Core KPI values
  traffic             INTEGER,            -- total website sessions
  conversions         INTEGER,            -- total donations / goals completed
  revenue             TEXT,               -- free text e.g. "£234.5k", "PKR 12.8M"
  email_open_rate     NUMERIC(5,2),       -- percentage e.g. 28.40
  roas                NUMERIC(5,2),       -- e.g. 4.20
  organic_traffic     INTEGER,            -- organic search sessions

  -- Change vs previous period (positive = up, negative = down)
  ch_traffic          NUMERIC(6,2),
  ch_conversions      NUMERIC(6,2),
  ch_revenue          NUMERIC(6,2),
  ch_email            NUMERIC(6,2),
  ch_roas             NUMERIC(6,2),
  ch_seo              NUMERIC(6,2),

  -- Priority alerts shown on dashboard (JSON array)
  -- Format: [{ "type": "warning"|"success"|"info", "tag": "SEO", "text": "..." }]
  alerts              JSONB DEFAULT '[]',

  -- Free-form notes for this period
  notes               TEXT,

  -- Audit fields
  created_at          TIMESTAMPTZ DEFAULT NOW(),
  updated_at          TIMESTAMPTZ DEFAULT NOW(),
  created_by          TEXT,               -- user email who last saved

  -- One record per BU per month
  UNIQUE (bu_id, period_year, period_month)
);

-- Index for fast lookups by BU + period
CREATE INDEX IF NOT EXISTS idx_kpi_monthly_bu_period
  ON kpi_monthly (bu_id, period_year, period_month);

-- ── Monthly Traffic Breakdown by Channel ───────────────────
-- Optional: store per-channel breakdown for the doughnut chart
CREATE TABLE IF NOT EXISTS traffic_channels (
  id              UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  bu_id           TEXT NOT NULL REFERENCES business_units(id),
  period_year     INTEGER NOT NULL,
  period_month    INTEGER NOT NULL,
  channel         TEXT NOT NULL,    -- 'organic', 'paid', 'email', 'social', 'direct', 'referral'
  sessions        INTEGER,
  percentage      NUMERIC(5,2),
  created_at      TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (bu_id, period_year, period_month, channel)
);

-- ── Strategy Goals (live progress tracking) ───────────────
CREATE TABLE IF NOT EXISTS strategy_goals (
  id              UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  bu_id           TEXT NOT NULL REFERENCES business_units(id),
  year            INTEGER NOT NULL DEFAULT 2026,
  pillar          TEXT NOT NULL,    -- 'Digital Growth', 'Supporter Retention', etc.
  title           TEXT NOT NULL,
  owner           TEXT,
  target_q        TEXT,             -- 'Q1', 'Q2', 'Q3', 'Q4'
  progress        INTEGER DEFAULT 0 CHECK (progress BETWEEN 0 AND 100),
  status          TEXT DEFAULT 'on-track' CHECK (status IN ('on-track','at-risk','delayed','complete')),
  notes           TEXT,
  created_at      TIMESTAMPTZ DEFAULT NOW(),
  updated_at      TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_strategy_goals_bu_year
  ON strategy_goals (bu_id, year);

-- ── Row Level Security (RLS) ────────────────────────────────
-- Enable RLS on all tables
ALTER TABLE business_units  ENABLE ROW LEVEL SECURITY;
ALTER TABLE kpi_monthly     ENABLE ROW LEVEL SECURITY;
ALTER TABLE traffic_channels ENABLE ROW LEVEL SECURITY;
ALTER TABLE strategy_goals  ENABLE ROW LEVEL SECURITY;

-- OPTION A — Open access (quick start, tighten later)
-- Allows the anon key to read/write. Fine for internal tools.
CREATE POLICY "allow_all_kpi"       ON kpi_monthly      FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "allow_all_bu"        ON business_units   FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "allow_all_channels"  ON traffic_channels FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "allow_all_goals"     ON strategy_goals   FOR ALL USING (true) WITH CHECK (true);

-- OPTION B — Authenticated only (uncomment to use instead of Option A)
-- Requires users to be logged in via Supabase Auth before reading/writing.
-- CREATE POLICY "auth_only_kpi"    ON kpi_monthly    FOR ALL USING (auth.role() = 'authenticated') WITH CHECK (auth.role() = 'authenticated');
-- CREATE POLICY "auth_only_goals"  ON strategy_goals FOR ALL USING (auth.role() = 'authenticated') WITH CHECK (auth.role() = 'authenticated');

-- ── Useful Views ────────────────────────────────────────────

-- Latest KPI per BU (most recent month)
CREATE OR REPLACE VIEW latest_kpi AS
  SELECT DISTINCT ON (bu_id)
    k.*, b.label, b.full_name, b.flag, b.currency
  FROM kpi_monthly k
  JOIN business_units b ON b.id = k.bu_id
  ORDER BY bu_id, period_year DESC, period_month DESC;

-- All BU performance summary for current month
CREATE OR REPLACE VIEW current_month_summary AS
  SELECT
    bu_id,
    b.label, b.flag,
    traffic, conversions, revenue, email_open_rate, roas, organic_traffic,
    ch_traffic, ch_conversions,
    period_year, period_month
  FROM kpi_monthly k
  JOIN business_units b ON b.id = k.bu_id
  WHERE period_year = EXTRACT(YEAR FROM NOW())
    AND period_month = EXTRACT(MONTH FROM NOW());

-- ── Sample data (optional — remove before production) ──────
-- Uncomment to insert one sample row for testing
/*
INSERT INTO kpi_monthly (bu_id, period_year, period_month, traffic, conversions, revenue, email_open_rate, roas, organic_traffic, ch_traffic, ch_conversions, ch_revenue, ch_email, ch_roas, ch_seo, alerts, notes)
VALUES (
  'irw', 2026, 4,
  45231, 1847, '£234.5k', 28.40, 4.20, 18900,
  12.4, 8.2, 22.1, 3.2, 0.4, 15.3,
  '[{"type":"warning","tag":"Strategy","text":"Donor loyalty programme delayed"},{"type":"success","tag":"SEO","text":"Organic traffic +15.3%"}]',
  'Strong Ramadan campaign performance. Email list grew by 3.2k this month.'
);
*/
