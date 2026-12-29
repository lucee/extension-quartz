/**
 * Removes the one-shot trigger created by triggerJob() once that run has finished.
 *
 * Quartz's own triggerJob() leaves a SimpleTrigger (MT_* in DEFAULT) with the smart misfire
 * policy, which is FIRE_NOW when repeatCount is 0. The Redis job store through 2.0.0.0-RC
 * does not record that fire for a stateful job (timesTriggered stays 0, nextFireTime stays
 * set, the trigger stays acquired). releaseTriggersInterval later moves it back to waiting
 * and it fires again. Unscheduling it here, after a success or a failure, means that
 * recovery has nothing left to release.
 *
 * A second triggerJob() while a stateful job is still running is blocked, then completed
 * by the misfire instruction without ever running. The job listener does not see that
 * trigger. triggerFinalized does, and the one-shot is removed. It is not run later.
 *
 * Not a configured listener: Quartz.getListeners() hides the job listener, and sync() does not write it out.
 */
component implements="JavaSettings" implementsJava="org.quartz.JobListener,org.quartz.SchedulerListener" {

    public static string function listenerName() {
        return "lucee-quartz-manual-run";
    }

    public function init(required any scheduler, string logName="scheduler") {
        variables.scheduler = arguments.scheduler;
        variables.logName = arguments.logName;
        variables.lastError=0;
        variables.suppressed=0;
        return this;
    }

    public string function getName() {
        return listenerName();
    }

    public void function jobToBeExecuted(context) {
    }

    public void function jobExecutionVetoed(context) {
        // a vetoed one-shot must not stay around for orphan recovery to fire
        removeManualTrigger(arguments.context);
    }

    public void function jobWasExecuted(context, jobException) {
        // jobException is set when the job threw; the one-shot is still finished
        removeManualTrigger(arguments.context);
    }

    public void function triggerFinalized(trigger) {
        if (isNull(arguments.trigger) || !QuartzUtil::isManualTrigger(arguments.trigger)) return;
        // timesTriggered stays 0 when the misfire instruction completes the trigger without a run
        var ran = false;
        try {
            ran = QuartzUtil::isSimpleTrigger(arguments.trigger) && arguments.trigger.getTimesTriggered() > 0;
        }
        catch (any ignore) {}
        if (!ran) {
            log log=variables.logName type="warn" text="Quartz Scheduler: manual trigger [#arguments.trigger.getKey()#] was finalized without running. A second triggerJob() while a stateful job is running is dropped after misfire.";
        }
        // this notification runs while the job store lock is held. The Redis lock is not
        // re-entrant, so unscheduling on this thread deadlocks. A new thread takes the lock
        // after this call returns.
        var key = arguments.trigger.getKey();
        var sched = variables.scheduler;
        var logName = variables.logName;
        try {
            thread name="lucee-quartz-manual-finalize-#createUUID()#" scheduler=sched triggerKey=key logName=logName {
                try {
                    attributes.scheduler.unscheduleJob(attributes.triggerKey);
                }
                catch (any e) {
                    log log=attributes.logName type="error" text="Quartz Scheduler: could not remove finalized manual trigger [#attributes.triggerKey#]: #e.message#";
                }
            }
        }
        catch (any e) {
            try {
                variables.scheduler.unscheduleJob(key);
            }
            catch (any again) {
                log log=variables.logName type="error" text="Quartz Scheduler: could not remove finalized manual trigger [#key#]: #again.message#";
            }
        }
    }

    public void function jobScheduled(trigger) {}
    public void function jobUnscheduled(triggerKey) {}
    public void function triggerPaused(triggerKey) {}
    public void function triggersPaused(triggerGroup) {}
    public void function triggerResumed(triggerKey) {}
    public void function triggersResumed(triggerGroup) {}
    public void function jobAdded(jobDetail) {}
    public void function jobDeleted(jobKey) {}
    public void function jobPaused(jobKey) {}
    public void function jobsPaused(jobGroup) {}
    public void function jobResumed(jobKey) {}
    public void function jobsResumed(jobGroup) {}
    // Errors of the scheduler thread, e.g. a job store (Redis) that rejects writes or cannot be reached.
    // Quartz's own logging is bound to slf4j-nop, so this is the only place they reach the log. (LDEV-7233)
    public void function schedulerError(msg, cause) {
        try {
            // a failing job is already logged by the job itself and must not hide a store error
            // Quartz reports it as msg "Job (<key> threw an exception." with cause "Job threw an unhandled exception."
            var causeMsg=isNull(arguments.cause) ? "" : (arguments.cause.getMessage()?:"");
            if(findNoCase("Job threw an unhandled exception", causeMsg)) return;
            // the Redis job store retries every 20 ms, log at most once a minute
            var tick=getTickCount();
            if(tick-variables.lastError<60000) {
                variables.suppressed++;
                return;
            }
            variables.lastError=tick;
            var more=variables.suppressed>0 ? " ("&variables.suppressed&" further errors suppressed)" : "";
            variables.suppressed=0;
            if(isNull(arguments.cause)) {
                logError("Quartz Scheduler error: "&(arguments.msg?:"")&more);
                return;
            }
            // the root cause first, Quartz's own message lists whole triggers
            var root=arguments.cause;
            var depth=0;
            while(!isNull(root.getCause()) && depth<10) { root=root.getCause(); depth++; }
            logError("Quartz Scheduler error: "&root.toString()&more&" - "&(arguments.msg?:""), arguments.cause);
        }
        catch(any ignore) {}
    }

    private void function logError(required string text, cause) {
        if(isNull(arguments.cause)) log log=variables.logName type="error" text=arguments.text;
        else log log=variables.logName type="error" text=arguments.text exception=arguments.cause;
    }
    public void function schedulerInStandbyMode() {}
    public void function schedulerStarted() {}
    public void function schedulerStarting() {}
    public void function schedulerShutdown() {}
    public void function schedulerShuttingdown() {}
    public void function schedulingDataCleared() {}

    private void function removeManualTrigger(required context) {
        var trigger=arguments.context.getTrigger();
        if(isNull(trigger) || !QuartzUtil::isManualTrigger(trigger)) return;
        try {
            arguments.context.getScheduler().unscheduleJob(trigger.getKey());
        }
        catch(any e) {
            var logName="application";
            try {
                var fromJob=arguments.context.getJobDetail().getJobDataMap().getString("log");
                if(!isNull(fromJob) && len(fromJob)) logName=fromJob;
            }
            catch(any ignore) {}
            log log=logName type="error" text="Quartz Scheduler: could not remove manual trigger [#trigger.getKey()#] after execution: #e.message#" exception=e;
        }
    }
}
