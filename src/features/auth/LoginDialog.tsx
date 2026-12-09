"use client";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { useUi } from "@/lib/ui-store";
import { AuthForm } from "./AuthForm";

/** The shared sign-in dialog (legacy #login-dialog). Open it with useUi.getState().openLogin("in" | "up"). */
export function LoginDialog() {
  const login = useUi((s) => s.login);
  const close = useUi((s) => s.closeLogin);
  return (
    <Dialog open={!!login} onOpenChange={(o) => !o && close(null)} title="Sign in" hideTitle small>
      {login && (
        <AuthForm
          mode={login.mode}
          onCancel={() => close(null)}
          onDone={(r) => {
            close(r);
            toast(r?.created ? "Welcome! Your account is ready." : "Signed in");
          }}
        />
      )}
    </Dialog>
  );
}
