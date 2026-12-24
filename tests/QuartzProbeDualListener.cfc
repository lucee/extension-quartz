/**
 * Dual listener for QuartzTriggerListenerTest: implements both JobListener and TriggerListener.
 */
component implementsJava="org.quartz.JobListener,org.quartz.TriggerListener" {

    public function init( struct properties = {} ) {
        variables.file = arguments.properties.file;
        variables.name = arguments.properties.name ?: "QuartzProbeDualListener";
        return this;
    }

    public string function getName() {
        return variables.name;
    }

    public void function jobToBeExecuted( context ) {
        record( "jobToBeExecuted", arguments.context.getJobDetail().getKey().getName() );
    }

    public void function jobExecutionVetoed( context ) {
        record( "jobExecutionVetoed", arguments.context.getJobDetail().getKey().getName() );
    }

    public void function jobWasExecuted( context, jobException ) {
        record( "jobWasExecuted", arguments.context.getJobDetail().getKey().getName() );
    }

    public void function triggerFired( trigger, context ) {
        record( "triggerFired", arguments.trigger.getJobKey().getName() );
    }

    public boolean function vetoJobExecution( trigger, context ) {
        return false;
    }

    public void function triggerMisfired( trigger ) {
        record( "triggerMisfired", arguments.trigger.getJobKey().getName() );
    }

    public void function triggerComplete( trigger, context, triggerInstructionCode ) {
        record( "triggerComplete", arguments.trigger.getJobKey().getName() );
    }

    private void function record( required string event, required string jobName ) {
        lock name="QuartzProbeDualListener:#variables.file#" timeout=5 {
            fileAppend( variables.file, arguments.event & " " & arguments.jobName & chr( 10 ) );
        }
    }
}
