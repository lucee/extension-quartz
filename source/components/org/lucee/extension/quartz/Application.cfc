/**
 * LDEV-7235: isolates the calls from Lucee core to the event gateway QuartzGateway.cfc.
 * Without this file, those gateway calls walk up to the user's webroot Application.cfc,
 * which can block them, for example an auth guard in onRequestStart(). Quartz then
 * silently doesn't start after a Lucee restart.
 *
 * With listenerMode="root", Lucee only uses the webroot Application.cfc, so this file
 * doesn't cover that mode. Listener mode root is fixed separately in Lucee core under its own ticket.
 */
component {
    this.name = "quartz-gateway";
    this.sessionManagement = false;
    this.clientManagement = false;
    this.setClientCookies = false;
    this.debug = false;
}
