-- Full Rent Match feature set inside APNA KAAM.
-- Additive migration: preserve existing APNA KAAM tables, auth, sessions and current listings.
ALTER TABLE public.rent_match_listings
  ADD COLUMN IF NOT EXISTS latitude double precision,
  ADD COLUMN IF NOT EXISTS longitude double precision;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.rent_match_listings'::regclass AND conname='rent_match_latitude_range') THEN
    ALTER TABLE public.rent_match_listings ADD CONSTRAINT rent_match_latitude_range CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.rent_match_listings'::regclass AND conname='rent_match_longitude_range') THEN
    ALTER TABLE public.rent_match_listings ADD CONSTRAINT rent_match_longitude_range CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180);
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS rent_match_area_type_created_idx ON public.rent_match_listings(area, property_type, created_at DESC);
CREATE INDEX IF NOT EXISTS rent_match_owner_status_created_idx ON public.rent_match_listings(owner_id, status, created_at DESC);

CREATE TABLE IF NOT EXISTS public.listing_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_id uuid NOT NULL REFERENCES public.rent_match_listings(id) ON DELETE CASCADE,
  author_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  author_name text NOT NULL CHECK (char_length(author_name) BETWEEN 1 AND 100),
  body text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.listing_comments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS rent_match_comments_public_read ON public.listing_comments;
CREATE POLICY rent_match_comments_public_read ON public.listing_comments FOR SELECT TO anon, authenticated
USING (EXISTS (SELECT 1 FROM public.rent_match_listings l WHERE l.id=listing_id AND
  (l.status='active' OR l.owner_id=(SELECT auth.uid()) OR (auth.jwt()->'app_metadata'->>'role')='admin')));
DROP POLICY IF EXISTS rent_match_comments_owner_insert ON public.listing_comments;
CREATE POLICY rent_match_comments_owner_insert ON public.listing_comments FOR INSERT TO authenticated
WITH CHECK (author_id=(SELECT auth.uid()) AND EXISTS
  (SELECT 1 FROM public.rent_match_listings l WHERE l.id=listing_id AND l.status='active'));
CREATE INDEX IF NOT EXISTS listing_comments_listing_created_idx ON public.listing_comments(listing_id,created_at);

CREATE TABLE IF NOT EXISTS public.listing_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  listing_id uuid NOT NULL REFERENCES public.rent_match_listings(id) ON DELETE CASCADE,
  reporter_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reason text NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 1000),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(listing_id,reporter_id)
);
ALTER TABLE public.listing_reports ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS rent_match_reports_owner_insert ON public.listing_reports;
CREATE POLICY rent_match_reports_owner_insert ON public.listing_reports FOR INSERT TO authenticated
WITH CHECK (reporter_id=(SELECT auth.uid()));
DROP POLICY IF EXISTS rent_match_reports_admin_read ON public.listing_reports;
CREATE POLICY rent_match_reports_admin_read ON public.listing_reports FOR SELECT TO authenticated
USING ((auth.jwt()->'app_metadata'->>'role')='admin');
CREATE INDEX IF NOT EXISTS listing_reports_created_idx ON public.listing_reports(created_at DESC);

CREATE TABLE IF NOT EXISTS public.agent_profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  business_name text NOT NULL CHECK (char_length(business_name) BETWEEN 2 AND 120),
  contact_phone text NOT NULL CHECK (char_length(contact_phone) BETWEEN 7 AND 30),
  bio text NOT NULL DEFAULT '' CHECK (char_length(bio)<=1000),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.agent_profiles ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS rent_match_agent_profile_owner_read ON public.agent_profiles;
CREATE POLICY rent_match_agent_profile_owner_read ON public.agent_profiles FOR SELECT TO authenticated USING (user_id=(SELECT auth.uid()));
DROP POLICY IF EXISTS rent_match_agent_profile_owner_insert ON public.agent_profiles;
CREATE POLICY rent_match_agent_profile_owner_insert ON public.agent_profiles FOR INSERT TO authenticated WITH CHECK (user_id=(SELECT auth.uid()));
DROP POLICY IF EXISTS rent_match_agent_profile_owner_update ON public.agent_profiles;
CREATE POLICY rent_match_agent_profile_owner_update ON public.agent_profiles FOR UPDATE TO authenticated
USING (user_id=(SELECT auth.uid())) WITH CHECK (user_id=(SELECT auth.uid()));

ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS listing_id uuid REFERENCES public.rent_match_listings(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS comment_id uuid REFERENCES public.listing_comments(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS notifications_listing_id_idx ON public.notifications(listing_id);
CREATE INDEX IF NOT EXISTS notifications_comment_id_idx ON public.notifications(comment_id);

CREATE OR REPLACE FUNCTION public.notify_rent_match_listing_comment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_owner uuid;
BEGIN
  SELECT owner_id INTO v_owner FROM public.rent_match_listings WHERE id=NEW.listing_id;
  IF v_owner IS NOT NULL AND v_owner<>NEW.author_id THEN
    INSERT INTO public.notifications(user_id,title,body,notification_type,listing_id,comment_id)
    VALUES(v_owner,'آپ کی پراپرٹی پر نیا کمنٹ','آپ کی Rent Match پراپرٹی پر نیا کمنٹ آیا ہے۔','general',NEW.listing_id,NEW.id);
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS rent_match_comment_notification ON public.listing_comments;
CREATE TRIGGER rent_match_comment_notification AFTER INSERT ON public.listing_comments
FOR EACH ROW EXECUTE FUNCTION public.notify_rent_match_listing_comment();

CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE IF NOT EXISTS private.user_entitlements (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  premium_until timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS private.agent_entitlements (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  package_code text NOT NULL,
  active_until timestamptz NOT NULL,
  listing_limit integer NOT NULL DEFAULT 40 CHECK (listing_limit BETWEEN 1 AND 40),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.user_entitlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.agent_entitlements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.user_entitlements,private.agent_entitlements FROM PUBLIC,anon,authenticated;

CREATE TABLE IF NOT EXISTS public.premium_payment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  plan_code text NOT NULL CHECK (plan_code IN ('premium_7_days','premium_15_days','premium_30_days','agent_starter_7_days','agent_professional_15_days','agent_business_30_days')),
  amount integer NOT NULL CHECK (
    (plan_code='premium_7_days' AND amount=300) OR (plan_code='premium_15_days' AND amount=500) OR
    (plan_code='premium_30_days' AND amount=900) OR (plan_code='agent_starter_7_days' AND amount=500) OR
    (plan_code='agent_professional_15_days' AND amount=900) OR (plan_code='agent_business_30_days' AND amount=1500)),
  payment_method text NOT NULL CHECK (payment_method IN ('easypaisa','jazzcash')),
  transaction_id text,
  payer_name text NOT NULL DEFAULT '',
  screenshot_path text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  admin_note text NOT NULL DEFAULT '',
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.premium_payment_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS rent_match_payment_owner_read ON public.premium_payment_requests;
CREATE POLICY rent_match_payment_owner_read ON public.premium_payment_requests FOR SELECT TO authenticated
USING (user_id=(SELECT auth.uid()) OR (auth.jwt()->'app_metadata'->>'role')='admin');
DROP POLICY IF EXISTS rent_match_payment_owner_insert ON public.premium_payment_requests;
CREATE POLICY rent_match_payment_owner_insert ON public.premium_payment_requests FOR INSERT TO authenticated
WITH CHECK (user_id=(SELECT auth.uid()) AND status='pending' AND reviewed_at IS NULL AND admin_note=''
  AND screenshot_path LIKE (user_id::text || '/%'));
CREATE INDEX IF NOT EXISTS premium_payment_requests_status_created_idx ON public.premium_payment_requests(status,created_at DESC);
CREATE INDEX IF NOT EXISTS premium_payment_requests_user_created_idx ON public.premium_payment_requests(user_id,created_at DESC);

CREATE OR REPLACE FUNCTION public.get_my_premium_status()
RETURNS timestamptz LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,private,auth
AS $$ SELECT e.premium_until FROM private.user_entitlements e WHERE e.user_id=auth.uid(); $$;

CREATE OR REPLACE FUNCTION public.get_my_agent_status()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,private,auth
AS $$
  SELECT jsonb_build_object('active',COALESCE(e.active_until>now(),false),'active_until',e.active_until,'listing_limit',e.listing_limit)
  FROM private.agent_entitlements e WHERE e.user_id=auth.uid()
  UNION ALL
  SELECT jsonb_build_object('active',false,'active_until',NULL,'listing_limit',NULL)
  WHERE NOT EXISTS (SELECT 1 FROM private.agent_entitlements e WHERE e.user_id=auth.uid())
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.get_listing_post_status()
RETURNS TABLE(is_allowed boolean,is_premium boolean,next_free_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private,auth
AS $$
DECLARE v_uid uuid:=auth.uid(); v_latest timestamptz; v_premium_until timestamptz; v_agent_until timestamptz;
BEGIN
  IF v_uid IS NULL THEN RETURN QUERY SELECT false,false,NULL::timestamptz; RETURN; END IF;
  IF (auth.jwt()->'app_metadata'->>'role')='admin' THEN RETURN QUERY SELECT true,true,NULL::timestamptz; RETURN; END IF;
  SELECT active_until INTO v_agent_until FROM private.agent_entitlements WHERE user_id=v_uid;
  IF v_agent_until IS NOT NULL AND v_agent_until>now() THEN RETURN QUERY SELECT true,false,NULL::timestamptz; RETURN; END IF;
  SELECT premium_until INTO v_premium_until FROM private.user_entitlements WHERE user_id=v_uid;
  IF v_premium_until IS NOT NULL AND v_premium_until>now() THEN RETURN QUERY SELECT true,true,NULL::timestamptz; RETURN; END IF;
  SELECT max(created_at) INTO v_latest FROM public.rent_match_listings WHERE owner_id=v_uid;
  RETURN QUERY SELECT (v_latest IS NULL OR v_latest<=now()-interval '10 days'),false,
    CASE WHEN v_latest IS NULL THEN NULL ELSE v_latest+interval '10 days' END;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_active_agent_profiles(p_user_ids uuid[])
RETURNS TABLE(user_id uuid,business_name text,contact_phone text,bio text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private
AS $$
  SELECT p.user_id,p.business_name,p.contact_phone,p.bio
  FROM public.agent_profiles p JOIN private.agent_entitlements e ON e.user_id=p.user_id
  WHERE p_user_ids IS NOT NULL AND cardinality(p_user_ids)<=100 AND p.user_id=ANY(p_user_ids) AND e.active_until>now();
$$;

CREATE OR REPLACE FUNCTION public.review_premium_payment(p_payment_id uuid,p_approve boolean,p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private,auth
AS $$
DECLARE v_request public.premium_payment_requests%rowtype; v_days integer; v_is_agent boolean;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'AUTH_REQUIRED'; END IF;
  IF (auth.jwt()->'app_metadata'->>'role') IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION 'ADMIN_ONLY'; END IF;
  SELECT * INTO v_request FROM public.premium_payment_requests WHERE id=p_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'PAYMENT_REQUEST_NOT_FOUND'; END IF;
  IF v_request.status<>'pending' THEN RAISE EXCEPTION 'PAYMENT_REQUEST_ALREADY_REVIEWED'; END IF;
  v_is_agent:=v_request.plan_code LIKE 'agent_%';
  v_days:=CASE v_request.plan_code WHEN 'premium_7_days' THEN 7 WHEN 'premium_15_days' THEN 15 WHEN 'premium_30_days' THEN 30
    WHEN 'agent_starter_7_days' THEN 7 WHEN 'agent_professional_15_days' THEN 15 WHEN 'agent_business_30_days' THEN 30 END;
  IF v_days IS NULL THEN RAISE EXCEPTION 'INVALID_PACKAGE'; END IF;
  IF p_approve THEN
    IF v_is_agent THEN
      INSERT INTO private.agent_entitlements(user_id,package_code,active_until,listing_limit,updated_at)
      VALUES(v_request.user_id,v_request.plan_code,now()+make_interval(days=>v_days),40,now())
      ON CONFLICT(user_id) DO UPDATE SET package_code=EXCLUDED.package_code,
        active_until=greatest(private.agent_entitlements.active_until,now())+make_interval(days=>v_days),listing_limit=40,updated_at=now();
    ELSE
      INSERT INTO private.user_entitlements(user_id,premium_until,updated_at)
      VALUES(v_request.user_id,now()+make_interval(days=>v_days),now())
      ON CONFLICT(user_id) DO UPDATE SET premium_until=greatest(COALESCE(private.user_entitlements.premium_until,now()),now())+make_interval(days=>v_days),updated_at=now();
    END IF;
  END IF;
  UPDATE public.premium_payment_requests SET status=CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    admin_note=left(coalesce(p_note,''),500),reviewed_at=now() WHERE id=p_payment_id;
  RETURN jsonb_build_object('success',true,'status',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    'user_id',v_request.user_id,'package_type',CASE WHEN v_is_agent THEN 'agent' ELSE 'premium' END);
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_rent_match_free_post_limit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,private,auth
AS $$
DECLARE v_premium_until timestamptz; v_agent_until timestamptz; v_listing_limit integer; v_active_count integer; v_latest timestamptz;
BEGIN
  IF (auth.jwt()->'app_metadata'->>'role')='admin' THEN RETURN NEW; END IF;
  IF auth.uid() IS NULL OR NEW.owner_id<>auth.uid() THEN RAISE EXCEPTION 'AUTH_REQUIRED'; END IF;
  SELECT active_until,listing_limit INTO v_agent_until,v_listing_limit FROM private.agent_entitlements WHERE user_id=NEW.owner_id;
  IF v_agent_until IS NOT NULL AND v_agent_until>now() THEN
    SELECT count(*) INTO v_active_count FROM public.rent_match_listings WHERE owner_id=NEW.owner_id AND status='active';
    IF v_active_count>=COALESCE(v_listing_limit,40) THEN RAISE EXCEPTION 'AGENT_LISTING_LIMIT_40'; END IF;
    RETURN NEW;
  END IF;
  SELECT premium_until INTO v_premium_until FROM private.user_entitlements WHERE user_id=NEW.owner_id;
  IF v_premium_until IS NOT NULL AND v_premium_until>now() THEN RETURN NEW; END IF;
  SELECT max(created_at) INTO v_latest FROM public.rent_match_listings WHERE owner_id=NEW.owner_id;
  IF v_latest IS NOT NULL AND v_latest>now()-interval '10 days' THEN RAISE EXCEPTION 'FREE_LISTING_LIMIT_10_DAYS'; END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_premium_status() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_my_premium_status() TO authenticated;
REVOKE ALL ON FUNCTION public.get_my_agent_status() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_my_agent_status() TO authenticated;
REVOKE ALL ON FUNCTION public.get_listing_post_status() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_listing_post_status() TO authenticated;
REVOKE ALL ON FUNCTION public.review_premium_payment(uuid,boolean,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.review_premium_payment(uuid,boolean,text) TO authenticated;
REVOKE ALL ON FUNCTION public.get_active_agent_profiles(uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_active_agent_profiles(uuid[]) TO anon,authenticated;
REVOKE ALL ON FUNCTION public.enforce_rent_match_free_post_limit() FROM PUBLIC,anon,authenticated;

UPDATE storage.buckets SET public=true,file_size_limit=26214400,
  allowed_mime_types=ARRAY['image/jpeg','image/png','image/webp','video/mp4','video/webm','video/quicktime']
WHERE id='rent-match-photos';
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('premium-payment-screenshots','premium-payment-screenshots',false,5242880,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT(id) DO UPDATE SET public=false,file_size_limit=5242880,allowed_mime_types=ARRAY['image/jpeg','image/png','image/webp'];
DROP POLICY IF EXISTS rent_match_payment_screenshot_owner_upload ON storage.objects;
CREATE POLICY rent_match_payment_screenshot_owner_upload ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id='premium-payment-screenshots' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text);
DROP POLICY IF EXISTS rent_match_payment_screenshot_owner_read ON storage.objects;
CREATE POLICY rent_match_payment_screenshot_owner_read ON storage.objects FOR SELECT TO authenticated
USING (bucket_id='premium-payment-screenshots' AND
  ((storage.foldername(name))[1]=(SELECT auth.uid())::text OR (auth.jwt()->'app_metadata'->>'role')='admin'));
DROP POLICY IF EXISTS rent_match_payment_screenshot_owner_delete ON storage.objects;
CREATE POLICY rent_match_payment_screenshot_owner_delete ON storage.objects FOR DELETE TO authenticated
USING (bucket_id='premium-payment-screenshots' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text);
