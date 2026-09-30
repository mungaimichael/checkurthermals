import { Outlet } from "@tanstack/react-router";
import * as React from "react";
import { Status } from "@glaze/core/components";
import { useTheme, useConnection } from "@glaze/core/hooks";

export function RootView() {
  useTheme();

  const connectionQuery = useConnection();

  React.useEffect(() => {
    return () => {
      window.glazeAPI?.glaze?.ipc?.disconnect();
    };
  }, []);

  return (
    <div className="h-full relative [&:not(:has([data-toolbar]))_.drag-region]:z-50">
      {/* Draggable top bar - fallback for when no toolbar is present */}
      <div className="drag-region fixed top-0 left-0 right-0 h-13" />
      <Outlet />

      {import.meta.env.DEV && connectionQuery.error ? (
        <div className="fixed bottom-12 right-2">
          <Status variant="error">Backend disconnected</Status>
        </div>
      ) : null}
    </div>
  );
}
