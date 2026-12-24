/**
 * LDEV-7023: CFC based custom tag that sets a variable for its caller the way the Quartz cfschedule tag does,
 * so the spec can check QuartzUtil::setCallerVariable() against a real caller scope.
 */
component {
	this.metadata.attributetype = "fixed";
	this.metadata.attributes = {
		"name": { required: true, type: "string" },
		"value": { required: true, type: "any" }
	};

	function init( required boolean hasEndTag, component parent ) {
		return this;
	}

	boolean function onStartTag( required struct attributes, required struct caller ) {
		org.lucee.extension.quartz.QuartzUtil::setCallerVariable( arguments.caller, arguments.attributes.name, arguments.attributes.value );
		return false;
	}
}
