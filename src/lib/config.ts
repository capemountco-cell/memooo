/**
 * Where Captain's backend lives. Both values are public by design: the
 * publishable key only identifies the project, and everything sensitive
 * (the Deepgram key) stays inside the Supabase function.
 */
export const SUPABASE_URL = "https://owmjaetntlnugtaelvkr.supabase.co";
export const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_CefXaO3ZU7sUQ2fhIsxl-g_ne1k313q";

/**
 * The AI write-up, live help and answers run in a second Supabase project
 * (fillsign), whose secrets hold the OpenAI key. Public by design, as above.
 */
export const AI_URL = "https://qxicmbqqyedtggaowvrr.supabase.co";
export const AI_PUBLISHABLE_KEY = "sb_publishable_2DraoIRP7pOVEWa6syJeFQ_iA6qyw5M";
