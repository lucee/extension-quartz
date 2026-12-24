/**
 * Trigger listener for QuartzTriggerListenerTest: a CFC with implementsJava="org.quartz.TriggerListener".
 * Appends one line per event to the file named in its config and can optionally veto job execution.
 */
component implementsJava="org.quartz.TriggerListener" {

    public function init( struct properties = {} ) {
        variables.file = arguments.properties.file;
        variables.name = arguments.properties.name ?: "QuartzProbeTriggerListener";
        variables.veto = arguments.properties.veto ?: false;
        return this;
    }

    public string function getName() {
        return variables.name;
    }

    public void function triggerFired( trigger, context ) {
        record( "triggerFired", arguments.trigger );
    }

    public boolean function vetoJobExecution( trigger, context ) {
        record( variables.veto ? "veto:true" : "veto:false", arguments.trigger );
        return variables.veto;
    }

    public void function triggerMisfired( trigger ) {
        record( "triggerMisfired", arguments.trigger );
    }

    public void function triggerComplete( trigger, context, triggerInstructionCode ) {
        record( "triggerComplete", arguments.trigger );
    }

    private void function record( required string event, required any trigger ) {
        lock name="QuartzProbeTriggerListener:#variables.file#" timeout=5 {
            fileAppend( variables.file, arguments.event & " " & arguments.trigger.getJobKey().getName() & chr( 10 ) );
        }
    }
}
