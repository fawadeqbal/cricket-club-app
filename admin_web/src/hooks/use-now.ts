"use client";

import * as React from "react";

const MINUTE = 60_000;
const subscribe = (cb: () => void) => {
  const t = setInterval(cb, MINUTE);
  return () => clearInterval(t);
};
const snapshot = () => Math.floor(Date.now() / MINUTE) * MINUTE;
const server = () => 0;

/** The current time to the minute, re-rendering each minute: for "in the last 30 days" style maths. */
export function useNow() {
  return React.useSyncExternalStore(subscribe, snapshot, server);
}
