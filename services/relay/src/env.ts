export type Env = {
  VERSION?: string;
  GIT_SHA?: string;
  RELAY_TOKEN?: string;
  TYPESAFE_API_KEY?: string;
  RATE_LIMIT?: RateLimit;
  UPSTREAM_TIMEOUT_MS?: string;
  LIVE_TIMEOUT_MS?: string;
};
