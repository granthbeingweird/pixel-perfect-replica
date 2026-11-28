import { useEffect, useRef, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { Mic, MicOff, Phone, PhoneOff, Video, VideoOff } from "lucide-react";
import { Room, RoomEvent, Track, type RemoteTrack } from "livekit-client";
import { Button } from "@/components/ui/button";
import { getCallAccess } from "@/lib/call.functions";

export function VideoCall({ roomId, partnerName }: { roomId: string; partnerName?: string | undefined }) {
  const access = useServerFn(getCallAccess);
  const active = useRef<Room | null>(null);
  const local = useRef<HTMLVideoElement>(null);
  const remote = useRef<HTMLVideoElement>(null);
  const audio = useRef<HTMLDivElement>(null);
  const [status, setStatus] = useState("idle");
  const [err, setErr] = useState("");
  const [mic, setMic] = useState(true);
  const [cam, setCam] = useState(false);

  useEffect(() => () => { void active.current?.disconnect(); }, []);

  const join = async (video: boolean) => {
    setErr(""); setStatus("connecting");
    try {
      const result = await access({ data: { roomId } });
      if (!result.ok) throw new Error(result.error);
      const room = new Room({ adaptiveStream: true, dynacast: true });
      active.current = room;
      room.on(RoomEvent.TrackSubscribed, (track: RemoteTrack) => {
        if (track.kind === Track.Kind.Video && remote.current) track.attach(remote.current);
        if (track.kind === Track.Kind.Audio && audio.current) audio.current.appendChild(track.attach());
      });
      room.on(RoomEvent.TrackUnsubscribed, (track) => track.detach());
      room.on(RoomEvent.Reconnecting, () => setStatus("reconnecting"));
      room.on(RoomEvent.Reconnected, () => setStatus("live"));
      room.on(RoomEvent.Disconnected, () => setStatus("idle"));
      await room.connect(result.url, result.token);
      await room.localParticipant.setMicrophoneEnabled(true);
      await room.localParticipant.setCameraEnabled(video);
      const camera = room.localParticipant.getTrackPublication(Track.Source.Camera)?.track;
      if (camera && local.current) camera.attach(local.current);
      setMic(true); setCam(video); setStatus("live");
    } catch (e) {
      await active.current?.disconnect(); active.current = null;
      setStatus("idle");
      setErr(e instanceof Error ? e.message : "Couldn’t connect the call. Check camera and microphone permissions.");
    }
  };

  return <section className="border-b border-border p-4">
    <p className="label">A little closer</p>
    <div className={status === "idle" ? "hidden" : "relative mt-3 aspect-video overflow-hidden rounded-md bg-foreground"}>
      <video ref={remote} autoPlay playsInline className="h-full w-full object-cover" />
      <video ref={local} autoPlay playsInline muted className="absolute bottom-2 right-2 w-1/3 rounded-md" />
      <div ref={audio} />
    </div>
    {status === "idle" ? <div className="mt-3 flex gap-2">
      <Button variant="outline" className="flex-1" onClick={() => join(true)}><Video />Video</Button>
      <Button variant="outline" className="flex-1" onClick={() => join(false)}><Phone />Audio</Button>
    </div> : <div>
      <p className="mt-2 text-xs text-muted-foreground">{status === "live" ? `On call · ${partnerName ?? "waiting for partner"}` : "Connecting…"}</p>
      <div className="mt-2 flex justify-center gap-2">
        <Button variant="ghost" size="icon" aria-label={mic ? "Mute" : "Unmute"} onClick={async () => { await active.current?.localParticipant.setMicrophoneEnabled(!mic); setMic(!mic); }}>{mic ? <Mic /> : <MicOff />}</Button>
        <Button variant="ghost" size="icon" aria-label={cam ? "Turn camera off" : "Turn camera on"} onClick={async () => {
          try { await active.current?.localParticipant.setCameraEnabled(!cam); setCam(!cam);
            const camera = active.current?.localParticipant.getTrackPublication(Track.Source.Camera)?.track;
            if (camera && local.current) camera.attach(local.current);
          } catch { setErr("Camera permission was denied."); }
        }}>{cam ? <Video /> : <VideoOff />}</Button>
        <Button variant="destructive" size="icon" aria-label="End call" onClick={() => { void active.current?.disconnect(); active.current = null; setStatus("idle"); }}><PhoneOff /></Button>
      </div>
    </div>}
    {err && <p role="alert" className="mt-3 text-xs text-destructive">{err}</p>}
  </section>;
}
