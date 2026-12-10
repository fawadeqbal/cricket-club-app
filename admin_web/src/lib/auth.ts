"use client";

import { useQuery } from "@tanstack/react-query";

export interface Me {
  name: string;
  email: string;
  role: string;
  demo: boolean;
}

/** The signed-in platform admin. Sample data until Supabase is connected. */
export const useMe = () => useQuery({ queryKey: ["me"], queryFn: async (): Promise<Me> => ({ name: "Fawad Iqbal", email: "owner@cricketclub.app", role: "Owner", demo: true }), staleTime: Infinity });

export function useSignOut() {
  return async () => {
    window.location.reload();
  };
}
