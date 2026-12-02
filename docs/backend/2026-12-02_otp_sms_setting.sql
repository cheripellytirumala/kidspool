-- OTP delivery switch, read by request-otp (_shared/otp.ts isDemoMode).
--   0 = test mode: no SMS; request-otp returns the code to the app.
--   1 = live: the code is sent by SMS through Telnyx
--       (secrets TELNYX_API_KEY, TELNYX_FROM_NUMBER).
-- A missing row means live SMS.

insert into public.app_settings (key, value, description) values
  ('otp_sms_enabled', 0, 'Sign-in codes: 1 = sent by SMS (Telnyx); 0 = test mode, no SMS and the app shows the code')
on conflict (key) do nothing;
