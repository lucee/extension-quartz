/**
 * Isolates Event Gateway calls to QuartzGateway.cfc from any user webroot Application.cfc.
 * Lucee's GatewayEngineImpl.call() executes /org/lucee/extension/quartz/QuartzGateway.cfc
 * through the active application listener. Without a local Application.cfc, Lucee walks up
 * to the webroot Application.cfc, where onRequestStart() guards (returning false, redirects,
 * auth checks) or onCFCRequest() can intercept init(), start(), and sendMessage(), leaving
 * the scheduler unstarted and sendGatewayMessage(..., {action:"state"}) returning "".
 */
component {
    this.name = "quartz-gateway";
    this.sessionManagement = false;
    this.clientManagement = false;
    this.setClientCookies = false;
    this.debug = false;
}
