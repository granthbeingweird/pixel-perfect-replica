import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export const getCallAccess = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(z.object({ roomId: z.string().uuid() }))
  .handler(async ({ data, context }) => {
    const { data: room, error } = await context.supabase.from("rooms")
      .select("id,expires_at").eq("id", data.roomId).maybeSingle();
    if (error || !room || +new Date(room.expires_at) < Date.now()) {
      return { ok: false as const, error: "This room is unavailable." };
    }
    const key = process.env['LIVEKIT_API_KEY'];
    const secret = process.env['LIVEKIT_API_SECRET'];
    const url = process.env['LIVEKIT_URL'];
    if (!key || !secret || !url) {
      return { ok: false as const, error: "Calling isn’t connected yet. Your host needs to connect LiveKit." };
    }
    const { AccessToken } = await import("livekit-server-sdk");
    const token = new AccessToken(key, secret, { identity: context.userId, ttl: "10m" });
    token.addGrant({ roomJoin: true, room: data.roomId, canPublish: true, canSubscribe: true });
    return { ok: true as const, token: await token.toJwt(), url };
  });