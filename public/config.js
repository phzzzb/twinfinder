// Supabase project (Project Settings → API). The publishable key is meant to be public;
// the row-level-security rules in supabase/schema.sql protect the data.
// Leave both empty to run the page in demo mode with example data.
window.TWIN_CONFIG = {
  supabaseUrl: "",
  supabaseAnonKey: "",
  // true once email (custom SMTP + Brevo key) is set up, see README
  emailEnabled: false,
};
