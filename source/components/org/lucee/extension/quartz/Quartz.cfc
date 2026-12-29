component extends="QuartzSupport" javaSettings='{
            "maven":[
                {
                    "groupId" : "org.quartz-scheduler",
                    "artifactId" : "quartz",
                    "version" : "2.3.2"
                },
                {
                    "groupId" : "org.slf4j",
                    "artifactId" : "slf4j-nop",
                    "version" : "1.7.36"
                },
                {
                    "groupId" : "org.lucee",
                    "artifactId" : "quartz-redis-jobstore",
                    "version" : "2.0.0.1"
                },
                {
                    "groupId" : "com.mchange",
                    "artifactId" : "c3p0",
                    "version" : "0.14.2"
                },
                {
                    "groupId" : "com.mchange",
                    "artifactId" : "mchange-commons-java",
                    "version" : "0.6.1"
                },
                {
                    "groupId" : "com.fasterxml.jackson.core",
                    "artifactId" : "jackson-core",
                    "version" : "2.18.12"
                },
                {
                    "groupId" : "com.fasterxml.jackson.core",
                    "artifactId" : "jackson-annotations",
                    "version" : "2.18.12"
                },
                {
                    "groupId" : "com.fasterxml.jackson.core",
                    "artifactId" : "jackson-databind",
                    "version" : "2.18.12"
                }
            ]
        }' {
    // import java packages
    import org.quartz.*;
    import org.quartz.impl.*;
    import org.quartz.impl.matchers.*;
    import java.util.*;


    static {
        static.instanceName="Lucee Quartz Scheduler";

        // Load URLJob and convert to a quartz Job class
        static.clazzURL=JavaCast("org.quartz.Job",new URLJob()).getClass(); 
        static.clazzURLSF = JavaCast("org.quartz.StatefulJob", new StatefulURLJob()).getClass();
       
        // Load ComponentJob and convert to a quartz Job class
        static.clazzCFC=JavaCast("org.quartz.Job",new ComponentJob()).getClass(); 
        static.clazzCFCSF = JavaCast("org.quartz.StatefulJob", new StatefulComponentJob()).getClass();

        // Load ConnectionProvider
        static.connProvName=JavaCast("org.quartz.utils.ConnectionProvider",new ConnectionProviderImpl()).getClass().getName(); 
    }

    variables.state="stopped";

    public void function init(string configFile) { 
		_init(configFile, variables);
    }

    /**
     * returns the path as-is when it already points to an existing file or into an existing directory
     * (absolute path), otherwise expands it (relative path, mapping, placeholder) (LDEV-6460)
     */
    public static string function resolvePath(required string path) {
        if(fileExists(arguments.path) || directoryExists(getDirectoryFromPath(arguments.path))) return arguments.path;
        return expandPath(arguments.path);
    }

	public static void function _init(string configFile, struct result) { 
        // load config
        result.configFile=resolvePath(arguments.configFile);
        result.configUntranslated = Quartz::readConfig(result.configFile);
        result.config = resolveEnvVar( result.configUntranslated);
        result.logName=result.config.logName?:"scheduler"; // TODO check if the log exist
        log log=result.logName type="debug" text="Quartz Scheduler: loaded config file [#result.configFile#]";
    }

    public void function start(boolean readJobs=false) {
        lock name="quartz-scheduler" {
            variables.state="starting";
            try {
                // Configure the scheduler properties programmatically
                var props = new Properties();
                props.put("org.quartz.scheduler.instanceName", static.instanceName);
                props.put("org.quartz.scheduler.instanceId", "AUTO");

                // Configure the thread pool
                var threadCount = trim(variables.config.threadPoolCount?:"10");
                props.put("org.quartz.threadPool.class", "org.quartz.simpl.SimpleThreadPool");
                props.put("org.quartz.threadPool.threadCount", threadCount);
                props.put("org.quartz.threadPool.threadPriority", trim(variables.config.threadPoolPriority?:"5"));
                props.put("org.quartz.threadPool.threadsInheritContextClassLoaderOfInitializingThread", "true");

                // Due triggers acquired+fired per cycle; Quartz defaults to 1, serializing dispatch per node. Default to threadCount. (LDEV-6468)
                var batchCount = trim(variables.config.batchTriggerAcquisitionMaxCount ?: threadCount);
                props.put("org.quartz.scheduler.batchTriggerAcquisitionMaxCount", batchCount);
                props.put("org.quartz.scheduler.batchTriggerAcquisitionFireAheadTimeWindow", trim(variables.config.batchTriggerAcquisitionFireAheadTimeWindow ?: "0"));
                variables.batchTriggerAcquisitionMaxCount = batchCount; // surfaced in getMetadataAsStruct()
                log log=variables.logName type="info" text="Quartz Scheduler: threadCount=#threadCount#, batchTriggerAcquisitionMaxCount=#batchCount#";

                var hasStore=readJobs;
                // store
                if(!isNull(variables.config.store.type)) {
                    
                    // Datasource
                    if("datasource"==variables.config.store.type) {
                        var ds = variables.config.store.datasource;
                        
                        // Configure JDBC job store with Lucee datasource
                        props.put("org.quartz.jobStore.class", "org.quartz.impl.jdbcjobstore.JobStoreTX");
                        props.put("org.quartz.jobStore.driverDelegateClass", "org.quartz.impl.jdbcjobstore.StdJDBCDelegate");
                        props.put("org.quartz.jobStore.dataSource", asString(ds));
                        props.put("org.quartz.jobStore.tablePrefix", asString(trim(variables.config.store.tablePrefix?:"QRTZ_")));

                        // Critical clustering configurations
                        props.put("org.quartz.jobStore.isClustered", asString(variables.config.store.cluster?:true)); // Force clustering to be true
                        props.put("org.quartz.jobStore.clusterCheckinInterval", asString(trim(variables.config.store.clusterCheckinInterval?:"15000")));
                        props.put("org.quartz.jobStore.acquireTriggersWithinLock", "true"); // Important for clustered environments
                        props.put("org.quartz.jobStore.lockHandler.class", "org.quartz.impl.jdbcjobstore.UpdateLockRowSemaphore");
                        props.put("org.quartz.jobStore.misfireThreshold", asString(trim(variables.config.store.misfireThreshold?:"60000")));
                    
                        
                        // Use our ConnectionProvider implementation for Lucee datasources
                        props.put("org.quartz.dataSource." & ds & ".connectionProvider.class", static.connProvName);
                        props.put("org.quartz.dataSource." & ds & ".datasource", asString(ds));
                        props.put("org.quartz.dataSource." & ds & ".log", asString(variables.logName));
                        
                        // TODO Optional credentials if specified
                        //if(!isNull(variables.config.store.username)) props.put("org.quartz.dataSource." & ds & ".username", asString(variables.config.store.username));
                        //if(!isNull(variables.config.store.password)) props.put("org.quartz.dataSource." & ds & ".password", asString(variables.config.store.password));
                        hasStore = true;
                        log log=variables.logName type="info" text="Quartz Scheduler: configured with Lucee datasource [#ds#]";
                    }
                    else if ("redis" == variables.config.store.type) {
                        // Configure Redis job store
                        props.put("org.quartz.jobStore.class", "net.joelinn.quartz.jobstore.RedisJobStore");
                        props.put("org.quartz.jobStore.keyPrefix",asString(variables.config.store.keyPrefix ?: "QRTZ_"));
                        props.put("org.quartz.jobStore.host", asString(variables.config.store.host ?: "localhost"));
                        props.put("org.quartz.jobStore.misfireThreshold", asString(variables.config.store.misfireThreshold ?: "60000"));
                        // recovery of the triggers of stopped or dead nodes, the defaults of the job store apply if not set
                        loop array=["clusterCheckinInterval","releaseTriggersInterval","heartbeatInterval","testOnBorrow"] item="local.redisSetting" {
                            if(!isNull(variables.config.store[redisSetting])) props.put("org.quartz.jobStore." & redisSetting, asString(variables.config.store[redisSetting]));
                        }
                        props.put("org.quartz.jobStore.port", asString(variables.config.store.port ?: "6379"));
                        if(!isNull(variables.config.store.password)) props.put("org.quartz.jobStore.password", asString(variables.config.store.password) );
                        props.put("org.quartz.jobStore.redisCluster",asString((variables.config.store.redisCluster?:false)==true));
                        props.put("org.quartz.jobStore.redisSentinel",asString((variables.config.store.redisSentinel?:false)==true));
                        props.put("org.quartz.jobStore.masterGroupName", asString(variables.config.store.masterGroupName ?: ""));
                        props.put("org.quartz.jobStore.database", asString(variables.config.store.database ?: 0));
                        props.put("org.quartz.jobStore.lockTimeout", asString(variables.config.store.lockTimeout ?: "30000"));
                        props.put("org.quartz.jobStore.ssl", asString((variables.config.store.ssl?:false)==true));
                        hasStore=true;
                        log log=variables.logName type="info" text="Quartz Scheduler: configured with Redis Storage";
                    }
                }
                variables.factory = new StdSchedulerFactory(props);
                variables.scheduler = variables.factory.getScheduler();
                // before start(), so a manual run cannot finish without this listener in place.
                // the scheduler listener removes an MT_* trigger that misfire completes without a run
                var manualRun=new ManualRunListener(variables.scheduler, variables.logName);
                variables.scheduler.getListenerManager().addJobListener(JavaCast("org.quartz.JobListener", manualRun));
                variables.scheduler.getListenerManager().addSchedulerListener(JavaCast("org.quartz.SchedulerListener", manualRun));

                // load listeners
                if(!isNull(config.listeners)) {
                    var existingListener=getListeners(true);
                    var isPrimaryFile = (variables.config.primary ?: (hasStore ? "store" : "file")) == "file";

                    // if file is primary, remove all existing listeners first so config is always authoritative
                    if(isPrimaryFile) {
                        removeConfiguredListeners();
                        existingListener = {};
                    }

                    loop array=config.listeners item="local.listenerData" {
                        try {
                            loadListener(listenerData,existingListener);
                        }
                        catch(ex) {
                            log log=variables.logName type="error" exception=ex;
                        }
                    }
                }

                // load jobs
                var isPrimaryFile = (config.primary ?: (hasStore ? "store" : "file")) == "file";
                if(!isNull(config.jobs)) {
                    var existingJobs=getExistingJobs();
                    
                    // we only load jobs from local, if there is no store or there are no jobs in store
                    if(!hasStore || isPrimaryFile || structCount(existingJobs)==0) {
                        
                        // handle deletions first if file is primary
                        if (isPrimaryFile && hasStore) {    
                            // create job ids from config
                            var configJobIds = {};
                            loop array=config.jobs item="local.jobData" {
                            var configJobName=static.jobName(jobData);
                            if(len(configJobName)) configJobIds[configJobName] = true;
                        }
                            loop collection=existingJobs item="local.key" {
                                // delete on the scheduler directly: deleteJob() syncs the config file from the scheduler and would drop the jobs not loaded yet
                            if (!structKeyExists(configJobIds, key)) variables.scheduler.deleteJob(existingJobs[key].job);
                            }
                        }
                        // update or add jobs
                        var loadedJobNames=structNew("casesensitive");
                    loop array=config.jobs item="local.jobData" {
                        if(isDuplicateJob(jobData, loadedJobNames)) continue;
                        try {
                                loadJob(jobData,existingJobs);
                            }
                            catch(ex) {
                                logLoadError(jobData, ex);
                            }
                        }
                    }
                }
                // jobs the store holds without a usable trigger are repaired, also when the store is authoritative (LDEV-7233)
                if(hasStore) repairJobs();
                variables.scheduler.start();
                variables.state="running";
            }
            catch(e) {
                log log=variables.logName type="error" exception=e;
                variables.state="failed";
                rethrow;
            }
            // The scheduler is running now. Writing the config file back is housekeeping: when it fails
            // (for example a trigger in the store without a JobDetail) the scheduler stays running, a failed
            // state would block getInstance(), the watcher and the listings of a scheduler that is firing jobs. (LDEV-6780)
            try {
                sync(true);
            }
            catch(e) {
                log log=variables.logName type="error" text="Quartz Scheduler: started, but the config file could not be synchronized: #e.message#" exception=e;
            }
        }

        // only the watcher of the latest start() is active, an older one ends at its next check. The state alone is
        // not enough, a restart is faster than the check interval, so the old watcher would see "running" again (LDEV-7227)
        var newWatcherId=createUniqueID();
        variables.watcherId=newWatcherId;
        thread cfc=this logName=variables.logName watcherId=newWatcherId {
            while(cfc.isCurrentWatcher(watcherId)) {
                var state=cfc.getState();
                if("running"!=state && "starting"!=state) break;
                try {
                    var configFile=getPageContext().getConfig().getDeployDirectory().getReal("config.quartz");
                    if(fileExists(configFile)) {
                        // load the data
                        var newData=deserializeJSON(fileRead(configFile));
                         
                        // add jobs
                        loop array=newData.jobs?:[] item="job" {
                            cfc.addJob(job);
                        }

                        // add listeners
                        loop array=newData.listeners?:[] item="listener" {
                            cfc.addListener(listener);
                        }

                        // change store, this actually need a restart
                        if(!isNull(newData.store)) {
                            // an invalid store is ignored, the current store stays, and the file is still consumed below,
                            // otherwise the stopped scheduler would hit the same file again on every start (LDEV-7225)
                            if(!isStruct(newData.store)) {
                                log log=logname type="warn" text="Quartz Scheduler: ignoring [store] in [#configFile#], it must be a struct but is #cfc.describeStore(newData.store)#, keeping the current store";
                            }
                            else {
                                cfc.stop();
                                try {
                                    cfc.sendMessageStatic(cfc.getConfigFile(),{
                                        "action":"updatestore"
                                        ,"store":serializeJSON(newData.store)
                                    });
                                }
                                catch(storeEx) {
                                    log log=logname type="error" text="Quartz Scheduler: could not update the store from [#configFile#]: #storeEx.message#" exception=storeEx;
                                }
                                finally {
                                    // always consume the file and start again, so a failed store update cannot leave the scheduler stopped
                                    try {
                                        if(fileExists(configFile)) fileDelete(configFile); // make sure the new startup does not pick up that file
                                    }
                                    finally {
                                        cfc.init(cfc.getConfigFile());
                                        cfc.start();
                                    }
                                }
                            }
                        }
                        if(fileExists(configFile)) fileDelete(configFile);
                    }

                    // LDEV-5618: import classic Lucee scheduled tasks from deploy/scheduler.xml
                    var schedulerXmlFile=getPageContext().getConfig().getDeployDirectory().getReal("scheduler.xml");
                    if(fileExists(schedulerXmlFile)) {
                        var allImported=true;
                        var importedCount=0;
                        try {
                            var importedJobs=ClassicMigrator::translateXmlToJobs(schedulerXmlFile);
                            loop array=importedJobs item="local.job" {
                                try {
                                    cfc.addJob(job);
                                    importedCount++;
                                }
                                catch(jobEx) {
                                    allImported=false;
                                    log log=logname type="error" text="Quartz Scheduler: failed to import job [#job.label?:job.url?:''#] from [#schedulerXmlFile#]: #jobEx.message#" exception=jobEx;
                                }
                            }
                            if(importedCount > 0) {
                                log log=logname type="info" text="Quartz Scheduler: imported #importedCount# job(s) from [#schedulerXmlFile#]";
                            }
                        }
                        catch(xmlEx) {
                            allImported=false;
                            log log=logname type="error" text="Quartz Scheduler: failed to parse [#schedulerXmlFile#]: #xmlEx.message#" exception=xmlEx;
                        }
                        if(fileExists(schedulerXmlFile)) {
                            if(allImported) {
                                fileDelete(schedulerXmlFile);
                            }
                            else {
                                var failedFile=schedulerXmlFile & ".failed";
                                if(fileExists(failedFile)) fileDelete(failedFile);
                                fileMove(schedulerXmlFile, failedFile);
                                log log=logname type="warn" text="Quartz Scheduler: renamed failed import file to [#failedFile#]";
                            }
                        }
                    }
                }
                catch(e) {
                    log log=logname type="error" exception=e;
                }
                sleep(10000);
            }
        }
	}

    /**
     * Re-reads the config file from disk and applies it to the running scheduler
     * without restarting the event gateway. Jobs and listeners are reconciled live
     * (added, updated and - when the file is authoritative - removed).
     *
     * A change to the `store` definition cannot be applied to a live scheduler, so
     * in that case the scheduler instance is restarted (the gateway stays up).
     */
    public function loadConfig() {
        // if the file on disk is byte-for-byte what we last loaded/persisted, there is
        // nothing to reconcile - return early without touching jobs, listeners or the file
        var raw = fileRead(variables.configFile);
        if(!isNull(variables.configRaw) && raw == variables.configRaw) {
            log log=variables.logName type="debug" text="Quartz Scheduler: config file [#variables.configFile#] unchanged, skipping reload";
            // an unchanged config does not mean the store is intact: repair jobs without a usable trigger (LDEV-7233)
            if(!isNull(variables.config.store.type) && !isNull(variables.scheduler) && "running"==getState()) {
                lock name="quartz-scheduler" {
                    if(repairJobs()>0) sync(true);
                }
            }
            return getState();
        }

        // capture the current store definition to detect store changes
        var oldStore = variables.configUntranslated.store ?: {};

        // re-read the config file from disk into variables.config / variables.configUntranslated
        _init(variables.configFile, variables);

        var newStore = variables.configUntranslated.store ?: {};

        // a changed store cannot be swapped on a live scheduler -> restart the instance
        if(serializeJSON(oldStore) != serializeJSON(newStore)) {
            log log=variables.logName type="info" text="Quartz Scheduler: store configuration changed, restarting scheduler to apply the new config";
            restart();
            return getState();
        }

        lock name="quartz-scheduler" {
            if(isNull(variables.scheduler) || variables.scheduler.isShutdown() || !variables.scheduler.isStarted()) {
                throw(
                    type="Schedule.SchedulerNotRunning",
                    message="Quartz Scheduler is not running",
                    detail="loadConfig() can only reconcile a running scheduler. Current state is [#getState()#]."
                );
            }
            var hasStore = !isNull(variables.config.store.type);

            // load listeners
            if(!isNull(variables.config.listeners)) {
                var existingListener=getListeners(true);
                var isPrimaryFile = (variables.config.primary ?: (hasStore ? "store" : "file")) == "file";

                // if file is primary, remove all existing listeners first so config is always authoritative
                if(isPrimaryFile) {
                    removeConfiguredListeners();
                    existingListener = {};
                }

                loop array=variables.config.listeners item="local.listenerData" {
                    try {
                        loadListener(listenerData,existingListener);
                    }
                    catch(ex) {
                        log log=variables.logName type="error" exception=ex;
                    }
                }
            }

            // load jobs
            var isPrimaryFile = (variables.config.primary ?: (hasStore ? "store" : "file")) == "file";
            if(!isNull(variables.config.jobs)) {
                var existingJobs=getExistingJobs();

                // we only load jobs from local, if there is no store or there are no jobs in store
                if(!hasStore || isPrimaryFile || structCount(existingJobs)==0) {

                    // handle deletions first if file is primary, so jobs removed from the
                    // config are also removed from the running scheduler on reload
                    if (isPrimaryFile) {
                        // create job ids from config
                        var configJobIds = {};
                        loop array=variables.config.jobs item="local.jobData" {
                            var configJobName=static.jobName(jobData);
                            if(len(configJobName)) configJobIds[configJobName] = true;
                        }
                        loop collection=existingJobs item="local.key" {
                            // delete on the scheduler directly: deleteJob() syncs the config file from the scheduler and would drop the jobs not loaded yet
                            if (!structKeyExists(configJobIds, key)) variables.scheduler.deleteJob(existingJobs[key].job);
                        }
                    }
                    // update or add jobs
                    var loadedJobNames=structNew("casesensitive");
                    loop array=variables.config.jobs item="local.jobData" {
                        if(isDuplicateJob(jobData, loadedJobNames)) continue;
                        try {
                                loadJob(jobData,existingJobs);
                        }
                        catch(ex) {
                            logLoadError(jobData, ex);
                        }
                    }
                }
            }
            if(hasStore) repairJobs();
            // persist the reconciled state back to the config file
            sync(true);
            log log=variables.logName type="info" text="Quartz Scheduler: reloaded config file [#variables.configFile#]";
        }
        return getState();
    }

    public function addListener(listenerData) {
        var existingListener = getListeners(true);
        loadListener(listenerData, existingListener);

        var listeners=configUntranslated.listeners?:nullValue();
        if(isNull(listeners)) local.listeners=configUntranslated["listeners"]=[];
        
        // update
        var insert=true;
        loop array=listeners index="local.i" item="local.data" {
            if(data.component==listenerData.component) {
                listeners[i]=listenerData;
                insert=false;
                break;
            }
        }

        // insert
        if(insert) arrayAppend(listeners, listenerData);
        sync();
    }

    private function sync(boolean async=false) {
        // start from the current config, so settings we do not manage here (thread pool, mcp, ...) survive
        var data=duplicate(variables.configUntranslated);
        data["jobs"]=keepUnscheduledJobs(exportJobs());
        data["listeners"]=variables.configUntranslated.listeners?:[];
        // only keep the store when it has content, an empty store is the same as no store (LDEV-7231)
        var storeDef=variables.configUntranslated.store?:{};
        if(isStruct(storeDef) ? structCount(storeDef)>0 : (isSimpleValue(storeDef) && len(trim(storeDef))>0)) data["store"]=storeDef;
        else structDelete(data,"store");
        if(structKeyExists(data,"primary") && isEmpty(data.primary)) structDelete(data,"primary");
        variables.configUntranslated=data;
        variables.config = resolveEnvVar(data);
        // remember exactly what we wrote, so loadConfig() can detect an unchanged file
        variables.configRaw = store(variables.configFile,variables.configUntranslated);
    }

    public static string function store(configFile,data) {
        var raw=serializeJSON(var:data,compact:false);
        Quartz::writeConfig(configFile,raw);
        return raw;
    }

    /**
     * writes config.json safely (LDEV-7231): the content goes to a temp file next to config.json,
     * the temp file is checked by size, the current config.json is kept as config.json.bak while
     * the temp file is moved into place, and the backup is deleted afterwards.
     * data is a struct (serialized pretty printed) or an already serialized JSON string.
     */
    public static void function writeConfig(required string configFile, required any data) {
        var json=isSimpleValue(arguments.data) ? arguments.data : serializeJSON(var:arguments.data,compact:false);
        var expected=arrayLen(charsetDecode(json,"UTF-8")); // bytes, not chars
        if(expected==0) throw "refusing to write an empty Quartz config";

        var tmp=arguments.configFile&".tmp";
        var bak=arguments.configFile&".bak";
        fileWrite(tmp,json,"UTF-8");
        if(getFileInfo(tmp).size!=expected) throw "Quartz config temp file is incomplete";

        // an empty config.json is never copied over the backup, the backup may hold the last good config
        if(fileExists(arguments.configFile) && getFileInfo(arguments.configFile).size>0) fileCopy(arguments.configFile,bak);
        fileMove(tmp,arguments.configFile);
        if(fileExists(bak)) fileDelete(bak);
    }

    /**
     * reads config.json (LDEV-7231): config.json, or config.json.bak when config.json is missing or empty (0 bytes).
     * when neither is usable, logs a warning and returns an empty config.
     */
    public static struct function readConfig(required string configFile) {
        for(var f in [arguments.configFile, arguments.configFile&".bak"]) {
            if(fileExists(f) && getFileInfo(f).size>0) {
                var cfg=deserializeJSON(fileRead(f,"UTF-8"));
                if(f!=arguments.configFile) log log="scheduler" type="warn" text="Quartz Scheduler: config file [#arguments.configFile#] is missing or empty, using the backup [#f#]";
                if(isStruct(cfg)) return cfg;
            }
        }
        log log="scheduler" type="warn" text="Quartz Scheduler: config file [#arguments.configFile#] is missing or empty, starting with an empty config";
        return {};
    }

    /**
     * detects whether a listener CFC implements org.quartz.JobListener, org.quartz.TriggerListener, or both (LDEV-6466)
     */
    private struct function detectListenerTypes(required any cfc) {
        var isJob=false;
        var isTrigger=false;
        var fnNames={};
        var cur=getMetadata(arguments.cfc);
        var depth=0;

        // walk the extends chain so empty subclasses inherit implementsJava and listener methods (LDEV-6466)
        while(isStruct(cur) && depth < 32) {
            depth++;
            var impl=cur.implementsJava?:"";
            if(len(trim(impl))) {
                loop list=impl item="local.iface" {
                    var trimmed=trim(iface);
                    if(trimmed=="org.quartz.JobListener") isJob=true;
                    else if(trimmed=="org.quartz.TriggerListener") isTrigger=true;
                }
            }
            loop array=cur.functions?:[] item="local.f" {
                fnNames[f.name]=true;
            }
            if(!structKeyExists(cur,"extends") || !isStruct(cur.extends)) break;
            cur=cur.extends;
        }

        if(!isJob && !isTrigger) {
            if(structKeyExists(fnNames,"triggerFired") || structKeyExists(fnNames,"vetoJobExecution") || structKeyExists(fnNames,"triggerMisfired") || structKeyExists(fnNames,"triggerComplete")) {
                isTrigger=true;
            }
            if(structKeyExists(fnNames,"jobToBeExecuted") || structKeyExists(fnNames,"jobExecutionVetoed") || structKeyExists(fnNames,"jobWasExecuted")) {
                isJob=true;
            }
            if(!isJob && !isTrigger) isJob=true;
        }

        return { "job": isJob, "trigger": isTrigger };
    }

    private void function removeConfiguredListeners() {
        var manager=variables.scheduler.getListenerManager();
        loop array=manager.getJobListeners() item="local.listener" {
            if(isNull(listener) || listener.getName()==ManualRunListener::listenerName()) continue;
            manager.removeJobListener(listener.getName());
        }
        loop array=manager.getTriggerListeners() item="local.listener" {
            if(isNull(listener)) continue;
            manager.removeTriggerListener(listener.getName());
        }
    }

    /**
     * loads a job and/or trigger listener (LDEV-6466)
     */
    public boolean function loadListener(listenerData,existingListener) {
        var manager=variables.scheduler.getListenerManager();
        log log=variables.logName type="debug" text="Quartz Scheduler: loading listener [#listenerData.component#]";
        var cfc=createObject("component",listenerData.component);
        if(structKeyExists(cfc,"init")) cfc.init(listenerData);
        var types=detectListenerTypes(cfc);
        var name=cfc.getName();
        var added=false;

        if(types.job && isNull(manager.getJobListener(name))) {
            manager.addJobListener(JavaCast("org.quartz.JobListener",cfc));
            log log=variables.logName type="debug" text="Quartz Scheduler: loaded job listener [#listenerData.component#]";
            added=true;
        }
        if(types.trigger && isNull(manager.getTriggerListener(name))) {
            manager.addTriggerListener(JavaCast("org.quartz.TriggerListener",cfc));
            log log=variables.logName type="debug" text="Quartz Scheduler: loaded trigger listener [#listenerData.component#]";
            added=true;
        }
        return added;
    }

    private struct function getExistingJobs() {
        var existingJobs=[:];
        var existingTriggers=[:];
        loop array=getTriggers() item="local.trigger" {
            // triggerJob() adds a one-shot (MT_* in DEFAULT) next to the configured trigger.
            // Mapping the job to that one-shot makes the next reload treat the schedule as changed.
            if(QuartzUtil::isManualTrigger(trigger)) continue;
            existingJobs[trigger.getJobKey().getName()]={
                "job":trigger.getJobKey(),
                "trigger":trigger.getKey()
            };
            existingTriggers[trigger.getKey().getName()]={
                "job":trigger.getJobKey(),
                "trigger":trigger.getKey()
            };
        }
        return existingJobs;
    }

    public function addJob(struct jobData) {
        var existingJobs = getExistingJobs();
        loadJob(jobData, existingJobs);

        var jobs=configUntranslated.jobs?:nullValue();
        if(isNull(jobs)) local.jobs=configUntranslated["jobs"]=[];
        
        // update
        var insert=true;
        loop array=jobs index="local.i" item="local.data" {
            // slug match
            if(!isNull(jobData.slug) &&  jobData.slug==(data.slug?:"32749234z3")) {
                jobs[i]=jobData;
                insert=false;
                break;
            }
            // component match
            else if(!isNull(jobData.component) &&  jobData.component==(data.component?:"32749234z3")) {
                jobs[i]=jobData;
                insert=false;
                break;
            }
            // url match
            else if(!isNull(jobData.url) &&  jobData.url==(data.url?:"32749234z3")) {
                jobs[i]=jobData;
                insert=false;
                break;
            }
        }

        // insert
        if(insert) arrayAppend(jobs, jobData);
        sync();
    }



    private function loadJob(struct data, existingJobs) {
        if(isNull(existingJobs)) existingJobs = getExistingJobs();
        var pause=data.pause?:false;

        var job=createJob(data);
        // a paused job's trigger is created in its own paused trigger group, see scheduleTrigger() (LDEV-6785)
        var trigger=createTrigger(data, pause?pausedTriggerGroup(job.getKey().getName()):"cfm");
        
        // job exists?
        if(structKeyExists(existingJobs, job.name)) {
            var jobKey = existingJobs[job.name].job;
            var existingTriggerKey = existingJobs[job.name].trigger;
            var jobDetail = variables.scheduler.getJobDetail(jobKey);

            // A trigger can exist without a matching JobDetail - e.g. an orphaned row in the
            // Redis/JDBC store, or a null trigger key. The job is then not really loaded, so we
            // must not read jobDetail. Remove the stale key(s) directly (our own deleteJob()
            // reads the JobDetail that is missing here) and fall through to scheduleTrigger().
            if(isNull(jobDetail) || isNull(existingTriggerKey)) {
                if(!isNull(existingTriggerKey)) variables.scheduler.unscheduleJob(existingTriggerKey);
                variables.scheduler.deleteJob(jobKey);
            }
            // different schedule or job data? -> delete so it gets rescheduled below.
            // The trigger name holds the schedule. The trigger group and "pause" are the state, which is
            // applied below without storing the trigger again (LDEV-6785)
            else if(existingTriggerKey.name!=trigger.name || !isJobDataMapEqual(jobDetail.getJobDataMap(),job.getJobDataMap(),"pause")) {
                deleteJob(jobKey);
            }
            else if(isStatelessTrigger(existingTriggerKey)) {
                // the trigger is stored but has no state, the scheduler never fires it (LDEV-7233)
                log log=variables.logName type="warn" text="Quartz Scheduler: trigger [#existingTriggerKey.toString()#] has no state, scheduling it again";
                variables.scheduler.deleteJob(jobKey);
            }
            else {
                // only "pause" differs, e.g. the job was paused or resumed in the scheduler: refresh the job data, the trigger stays
                if(!isJobDataMapEqual(jobDetail.getJobDataMap(),job.getJobDataMap())) variables.scheduler.addJob(job,true,true);
                // change state of existing jobs
                changeState(pause, jobKey, existingTriggerKey);
                //dump("------ update "&job.name&" ------");
                return;
            }
        }
        // a JobDetail without a trigger (e.g. a write to the store failed halfway) is not in existingJobs and
        // scheduleJob(job, trigger) would throw ObjectAlreadyExistsException, so replace the JobDetail (LDEV-7233)
        else if(!isNull(variables.scheduler.getJobDetail(job.getKey()))) {
            log log=variables.logName type="warn" text="Quartz Scheduler: job [#job.getKey().toString()#] has no trigger, scheduling it again";
            scheduleTrigger(job, trigger, pause, true);
            return;
        }
                
        scheduleTrigger(job, trigger, pause);
        // dump("------ add "&job.name&" ------");
        log log=variables.logName type="debug" text="Quartz Scheduler: loaded job [#data.label#] with schedule [#data.cron?:("every "&data.interval&" second(s)")#]";
	} 

    /**
     * Stores a job with its trigger. A paused job's trigger is in its own trigger group (pausedTriggerGroup()),
     * which is paused before the trigger is stored: the job stores store a trigger of a paused group as paused.
     * Storing the trigger first and pausing it afterwards leaves a gap in which the scheduler thread of this
     * or of any other node on the same store can acquire the runnable trigger and fire the paused job. (LDEV-6785)
     */
    private function scheduleTrigger(job, trigger, boolean pause, boolean replace=false) {
        var sched=variables.scheduler;
        if(pause) sched.pauseTriggers(GroupMatcher::triggerGroupEquals(trigger.getKey().getGroup()));
        if(arguments.replace) {
            var triggers=new HashSet();
            triggers.add(trigger);
            sched.scheduleJob(job, triggers, true);
        }
        else sched.scheduleJob(job, trigger);
        // for a job store that does not store a trigger of a paused group as paused
        if(pause && "PAUSED"!=sched.getTriggerState(trigger.getKey()).name()) sched.pauseTrigger(trigger.getKey());
    }

    private void function logLoadError(jobData, ex) {
        var name=isStruct(arguments.jobData) ? (arguments.jobData.label?:static.jobName(arguments.jobData)) : "";
        log log=variables.logName type="error" text="Quartz Scheduler: could not load job [#name#]: #arguments.ex.message#" exception=arguments.ex;
    }

    /**
     * true for a stored trigger that may still fire but is in state NONE. The Redis job store leaves a trigger like
     * that when a write fails between removing the old state and adding the new one; it never fires again. (LDEV-7233)
     */
    private boolean function isStatelessTrigger(required triggerKey) {
        if("NONE"!=variables.scheduler.getTriggerState(arguments.triggerKey).name()) return false;
        var trigger=variables.scheduler.getTrigger(arguments.triggerKey);
        return !isNull(trigger) && trigger.mayFireAgain();
    }

    /**
     * Repairs jobs whose JobDetail is in the store but that have no usable trigger (LDEV-7233).
     * Works from what the store holds, so it is safe when the store is authoritative: a job that is not in the
     * store at all (deleted on another node) is not added again, and healthy jobs are not touched.
     * @return the number of repaired jobs
     */
    private numeric function repairJobs() {
        var repaired=0;
        var sched=variables.scheduler;
        try {
            var fileIsPrimary=(variables.config.primary?:"store")=="file" && isArray(variables.config.jobs?:nullValue());
            // job names are case-sensitive
            var configured=structNew("casesensitive");
            loop array=(variables.config.jobs?:[]) item="local.jobData" {
                if(isStruct(jobData)) configured[static.jobName(jobData)]=jobData;
            }
            var scheduled=structNew("casesensitive");
            loop array=getTriggerData() item="local.entry" {
                var key=entry.trigger.getKey();
                if(QuartzUtil::isManualTrigger(entry.trigger)) continue;
                var triggerJob=entry.trigger.getJobKey().getName();
                scheduled[triggerJob]=true;
                if("NONE"==entry.state.name() && entry.trigger.mayFireAgain() && (key.getGroup()=="cfm" || isPausedTriggerGroup(key.getGroup()))) {
                    try {
                        // same trigger, stored again so it gets a state; a paused trigger group stays paused.
                        // A job paused with pauseJob() keeps its trigger in "cfm", only the config knows it was paused.
                        var triggers=new HashSet();
                        triggers.add(entry.trigger);
                        sched.scheduleJob(entry.job, triggers, true);
                        var cfgJob=configured[triggerJob]?:{};
                        var wasPaused=cfgJob.pause?:false;
                        if(isBoolean(wasPaused) && wasPaused && "PAUSED"!=sched.getTriggerState(key).name()) sched.pauseTrigger(key);
                        repaired++;
                        log log=variables.logName type="warn" text="Quartz Scheduler: trigger [#key.toString()#] had no state and was scheduled again";
                    }
                    catch(ex) {
                        log log=variables.logName type="error" text="Quartz Scheduler: could not repair trigger [#key.toString()#]: #ex.message#" exception=ex;
                    }
                }
            }

            loop collection=sched.getJobKeys(GroupMatcher::jobGroupEquals("cfm")) index="local.i" item="local.jobKey" {
                var name=jobKey.getName();
                if(structKeyExists(scheduled, name)) continue;
                try {
                    var detail=sched.getJobDetail(jobKey);
                    if(isNull(detail)) continue;
                    // the file is authoritative and does not have this job
                    if(fileIsPrimary && !structKeyExists(configured, name)) {
                        sched.deleteJob(jobKey);
                        continue;
                    }
                    // the stored job data wins over a possibly outdated config, which only adds startAt, endAt and pause
                    var data=duplicate(configured[name]?:{});
                    structDelete(data, "cron");
                    structDelete(data, "interval");
                    loop collection=detail.getJobDataMap() index="local.k" item="local.v" {
                        if(k=="log" || k=="schedule" || (k=="pause" && structKeyExists(data, "pause"))) continue;
                        data[k]=v;
                    }
                    if(compare(static.jobName(data), name)!=0) {
                        log log=variables.logName type="error" text="Quartz Scheduler: job [#jobKey.toString()#] has no trigger and cannot be repaired automatically";
                        continue;
                    }
                    if(!isNull(data.endAt) && parseDateTime(data.endAt)<=now()) continue;
                    loadJob(data, {});
                    repaired++;
                }
                catch(ex) {
                    log log=variables.logName type="error" text="Quartz Scheduler: could not repair job [#jobKey.toString()#]: #ex.message#" exception=ex;
                }
            }
        }
        catch(e) {
            log log=variables.logName type="error" text="Quartz Scheduler: could not check the store for jobs without a trigger: #e.message#" exception=e;
        }
        return repaired;
    }

    /**
     * exportJobs() only lists jobs with a trigger. A configured job whose JobDetail is still in the store without
     * one must stay in the config file, otherwise the next sync() loses it. A deleted job has no JobDetail. (LDEV-7233)
     */
    private array function keepUnscheduledJobs(required array exported) {
        if(isNull(variables.scheduler) || !isArray(variables.config.jobs?:nullValue())) return arguments.exported;
        var present=structNew("casesensitive");
        loop array=arguments.exported item="local.job" { present[static.jobName(job)]=true; }
        var resolved=variables.config.jobs;
        var raw=variables.configUntranslated.jobs?:[];
        loop from=1 to=min(arrayLen(resolved), arrayLen(raw)) index="local.i" {
            if(!isStruct(resolved[i])) continue;
            var name=static.jobName(resolved[i]);
            if(!len(name) || structKeyExists(present, name)) continue;
            var jobKey=new JobKey(name, "cfm");
            if(variables.scheduler.checkExists(jobKey)) {
                var hasTrigger=false;
                for(var trigger in variables.scheduler.getTriggersOfJob(jobKey)) {
                    if(!QuartzUtil::isManualTrigger(trigger)) hasTrigger=true;
                }
                if(hasTrigger) continue;
                arrayAppend(arguments.exported, duplicate(raw[i]));
                present[name]=true;
                log log=variables.logName type="warn" text="Quartz Scheduler: job [#name#] has no trigger, kept in the config file";
            }
        }
        return arguments.exported;
    }

    /**
     * the trigger group of a paused job, see scheduleTrigger(); no longer than the trigger name (LDEV-6785)
     */
    private string function pausedTriggerGroup(required string jobName) {
        return "cfm-paused-"&arguments.jobName;
    }

    private boolean function isPausedTriggerGroup(required string group) {
        return left(arguments.group, 11)=="cfm-paused-";
    }

    /**
     * Moves the triggers of a job that is resumed out of their paused trigger group (scheduleTrigger()) to "cfm".
     * Left in the paused group, a job store that stores the trigger again (misfire handling does) would pause it again. (LDEV-6785)
     */
    private void function releasePausedTriggers(jobKey) {
        var sched=variables.scheduler;
        for(var trigger in sched.getTriggersOfJob(arguments.jobKey)) {
            var key=trigger.getKey();
            if(!isPausedTriggerGroup(key.getGroup())) continue;
            sched.rescheduleJob(key, trigger.getTriggerBuilder().withIdentity(key.getName(), "cfm").build());
            // the group is empty now, drop its paused flag
            sched.resumeTriggers(GroupMatcher::triggerGroupEquals(key.getGroup()));
        }
    }
    
    private function changeState(pause, job,trigger) {
        var state=getScheduler().getTriggerState(trigger);
        if(pause) {
            if("PAUSED"!=state.name()) pauseJob(job);
        }
        else {
            if("PAUSED"==state.name()) resumeJob(job);
            // running, but still in its paused trigger group: resumed in the store, not through resumeJob()/resumeAllJobs()
            else releasePausedTriggers(job);
        }
    }


    /**
     * readable job name: the slug, falling back to the url or component; empty when the job has none of them.
     * Used everywhere the extension builds or looks up a job key, so all places use the same name (LDEV-6582)
     */
    public static string function jobName(required struct jobData) {
        var name="";
        if(len(trim(arguments.jobData.slug?:""))) name=trim(arguments.jobData.slug);
        else if(len(trim(arguments.jobData.url?:""))) name=trim(arguments.jobData.url);
        else name=trim(arguments.jobData.component?:arguments.jobData.cfc?:"");
        // the Redis job store splits its keys on ":", so a name must not contain one
        return replace(name, ":", "_", "all");
    }

    /**
     * readable trigger name: the job name plus the schedule, "<job> [<cron>]" or "<job> [every <seconds>s]" (no ":", see jobName()) (LDEV-6582)
     */
    public static string function triggerName(required struct jobData) {
        var name=static.jobName(arguments.jobData);
        if(!isNull(arguments.jobData.interval)) {
            // "36000" and "36000.0" are the same schedule and must give the same name: the job store hands
            // the interval back as a string like "36000.0", a different name would reschedule the job on every reload. (LDEV-6780)
            var interval=arguments.jobData.interval;
            if(isNumeric(interval) && val(interval)==int(val(interval))) interval=int(val(interval));
            return name&" [every "&interval&"s]";
        }
        return name&" ["&(arguments.jobData.cron?:"")&"]";
    }

    /**
     * true when a job with the same name was already loaded from the config; logs an error naming both jobs,
     * the first one is kept (LDEV-6582)
     */
    private boolean function isDuplicateJob(required struct jobData, required struct loadedJobNames) {
        var name=static.jobName(arguments.jobData);
        if(!len(name)) return false;
        var label=arguments.jobData.label?:name;
        if(structKeyExists(arguments.loadedJobNames, name)) {
            log log=variables.logName type="error" text="Quartz Scheduler: job [#label#] has the same name [#name#] as job [#arguments.loadedJobNames[name]#], it is skipped and job [#arguments.loadedJobNames[name]#] is kept. Give one of them a different slug.";
            return true;
        }
        arguments.loadedJobNames[name]=label;
        return false;
    }

    private function createJob(jobData) {
        var defaultLabel="";
        var ignores={};
        var isStateful = jobData.stateful ?: false;
        // URL Job
        if(!isNull(jobData.url)) {
            ignores["url"]="";
            defaultLabel=jobData.url;
            if(structKeyExists(jobData, "slug")) {
                jobData.id=static.jobName(jobData);
            }
            else {
                jobData.id=static.jobName(jobData);
            }
             // TODO make better
            ignores["id"]="";
            var builder = JobBuilder::newJob(isStateful?static.clazzURLSF:static.clazzURL)
                .withIdentity(jobData.id, "cfm")
                .usingJobData("url", jobData.url);
        }
        // Component Job
        else if(!isNull(jobData.component) || !isNull(jobData.cfc)){
            defaultLabel=jobData.component?:jobData.cfc;
            ignores["component"]="";
            ignores["cfc"]="";
            if(structKeyExists(jobData, "slug")) {
                jobData.id=static.jobName(jobData);
            }
            else {
                jobData.id=static.jobName(jobData);
            }
            ignores["id"]="";
            var builder = JobBuilder::newJob(isStateful?static.clazzCFCSF:static.clazzCFC)
                .withIdentity(jobData.id, "cfm")
                .usingJobData("component", jobData.component?:jobData.cfc);
        }
        else {
            throw "invalid job defintion [#serializeJSON(jobData)#], missing `url` or `component`";
        }
        if(!isNull(jobData.cron)) {
            ignores["schedule"]="";
            ignores["cron"]="";
            builder
            .usingJobData("schedule", "cron")
            .usingJobData("cron", jobData.cron);
        }
        else if(!isNull(jobData.interval)) {
            ignores["schedule"]="";
            ignores["interval"]="";
            builder
            .usingJobData("schedule", "interval")
            .usingJobData("interval", jobData.interval);
        }

        ignores["log"]="";
        ignores["label"]="";
        builder
            .usingJobData("log", variables.logName)
            .usingJobData("label", jobData.label?:defaultLabel);

        // we add all addional data we got to the job data
        loop struct=jobData index="local.k" item="local.v" {
            if(!isSimpleValue(v) || structKeyExists(ignores,k)) continue;
            builder.usingJobData(k, v);
        }
        return builder.build();                        
    }

    private function createTrigger(jobData, string group="cfm") {

                    // define trigger
        var builder=TriggerBuilder::newTrigger();

                    // when to start?
                    if(!isNull(jobData.startAt)) {
                        builder.startAt(parseDateTime(jobData.startAt));
                    }
                    else builder.startNow();

                    // when to end
                    if(!isNull(jobData.endAt)) {
                        builder.endAt(parseDateTime(jobData.endAt));
                    }

        // shedule interval
                    if(!isNull(jobData.interval)) {
                        var simpleSchedule = SimpleScheduleBuilder::simpleSchedule()
                            .withIntervalInSeconds(jobData.interval)
                            .repeatForever();
                        // interval default keeps Quartz's smart policy unless overridden
                        applySimpleMisfirePolicy(simpleSchedule, resolveMisfirePolicy(jobData, "smart"));
                        builder
                        .withIdentity(static.triggerName(jobData), arguments.group)
                        .withSchedule(simpleSchedule);
                    }
        // shedule cron
                    else if(!isNull(jobData.cron)) {
                        var cronSchedule = CronScheduleBuilder::cronSchedule(jobData.cron);
                        // cron default "doNothing" (wait for next fire); Quartz's smart policy collapses missed cron fires and drops the rest. (LDEV-6468)
                        applyCronMisfirePolicy(cronSchedule, resolveMisfirePolicy(jobData, "doNothing"));
                        builder
                        .withIdentity(static.triggerName(jobData), arguments.group)
                        .withSchedule(cronSchedule);
                    }
                    else {
            throw "invalid job defintion [#serializeJSON(jobData)#], missing `cron` or `interval`";
        }
        return builder.build();
    }

    /**
     * Resolve the misfire policy for a job: per-job overrides global config, which overrides the
     * schedule-type default. Values (case-insensitive): "smart", "doNothing", "fireAndProceed"
     * (alias "fireOnceNow"/"fireNow"), "ignoreMisfires".
     */
    private string function resolveMisfirePolicy(jobData, string defaultPolicy) {
        return trim(jobData.misfirePolicy ?: variables.config.misfirePolicy ?: arguments.defaultPolicy);
    }

    // Apply a misfire policy to a CronScheduleBuilder. "smart" leaves Quartz's default untouched.
    private function applyCronMisfirePolicy(schedule, string policy) {
        switch(lCase(trim(arguments.policy))) {
            case "donothing":
                schedule.withMisfireHandlingInstructionDoNothing();
                break;
            case "fireandproceed": case "fireoncenow": case "firenow":
                schedule.withMisfireHandlingInstructionFireAndProceed();
                break;
            case "ignoremisfires":
                schedule.withMisfireHandlingInstructionIgnoreMisfires();
                break;
            // "smart" (or anything unrecognized) => leave Quartz's SMART_POLICY default
        }
        return schedule;
    }

    // Apply a misfire policy to a SimpleScheduleBuilder. "smart" leaves Quartz's default untouched.
    private function applySimpleMisfirePolicy(schedule, string policy) {
        switch(lCase(trim(arguments.policy))) {
            case "donothing":
                // simple triggers have no do-nothing; keep remaining count without catching up
                schedule.withMisfireHandlingInstructionNextWithRemainingCount();
                break;
            case "fireandproceed": case "fireoncenow": case "firenow":
                schedule.withMisfireHandlingInstructionFireNow();
                break;
            case "ignoremisfires":
                schedule.withMisfireHandlingInstructionIgnoreMisfires();
                break;
            // "smart" (or anything unrecognized) => leave Quartz's SMART_POLICY default
        }
        return schedule;
    }

	public void function stop() {
        
        if(isNull(variables.scheduler) || variables.scheduler.isShutdown() || !variables.scheduler.isStarted()) {
            variables.state="stopped";
            return;
        }
       
        lock name="quartz-scheduler" {
            log log=variables.logName type="debug" text="Quartz Scheduler: stopping";
            try {
                variables.state="stopping";
                variables.scheduler.shutdown(true);
                variables.scheduler=nullValue();
                variables.state="stopped";
            }
            catch(e) {
                variables.state="error";
            }
            log log=variables.logName type="debug" text="Quartz Scheduler: stopped";
        }
	}

	public void function restart() {
        stop();
        start();
	}
    

	package string function getScheduler() {
        return variables.scheduler;
	} 

    public function deleteJob(name,string group) {
        var map=actionOnJob("deleteJob",name,group?:nullValue());
        
        /* becausse sync takes the jobs from quartz anyway, this does not matter
        var jobs=configUntranslated.jobs?:nullValue();
        if(!isNull(jobs)) {
            local.cfc=map["component"]?:nullValue();
            local.url=map["url"]?:nullValue();    
            for(var i=len(jobs);i>0;i--) {
                if(!isNull(cfc) && jobs[i].component==cfc) {
                    arrayDeleteAt(jobs, i);
                    break;
                }
                else if(!isNull(local.url) && jobs[i].url==local.url) {
                    arrayDeleteAt(jobs, i);
                    break;
                }
            }
        }*/
        sync();
	} 

    public function resumeJob(name,string group) {
        if(!isNull(variables.scheduler)) {
            if(isSimpleValue(name)) local.jk=new JobKey(name,arguments.group?:"DEFAULT");
            else local.jk=name;
            releasePausedTriggers(local.jk);
        }
        actionOnJob("resumeJob",name,group?:nullValue());
        sync();
	} 

	public function pauseJob(name,string group) {
        actionOnJob("pauseJob",name,group?:nullValue());
        sync();
	} 

    /**
     * Run the job once, now. Adds a one-shot SimpleTrigger (MT_* in group DEFAULT) beside the
     * configured trigger. Listing reports it as a pending manual run until it fires. export/sync,
     * getExistingJobs() and loadConfig() ignore it, so it is never the job's saved schedule.
     *
     * Not Scheduler.triggerJob(): that trigger keeps the smart misfire policy, and for a
     * SimpleTrigger with repeatCount 0 smart means FIRE_NOW. quartz-redis-jobstore 1.2.0.1-RC
     * and 2.0.0.0-RC both leave a stateful one-shot acquired (timesTriggered stays 0,
     * nextFireTime stays set). releaseTriggersInterval (job store default 600000 ms, only
     * passed through when store.releaseTriggersInterval is set) then returns it to waiting
     * and FIRE_NOW runs it again. RESCHEDULE_NEXT_WITH_EXISTING_COUNT has no further fire
     * once that original instant has passed. ManualRunListener also unschedules it when the
     * run finishes, whether the job returns or throws.
     */
    public function triggerJob(name,string group) {
        var strName="";
        if(isSimpleValue(name)) {
            local.jk=new JobKey(name,group);
            strName=name;
        }
        else {
            local.jk=name;
            try{strName=jk.getName();}catch(ex) {}
        }
        var sched=variables.scheduler;
        if(isNull(sched)) throw "there is no scheduler initalized";
        if(isNull(sched.getJobDetail(local.jk))) throw "there is no job [#strName#]";

        // repeatCount 0 is a single fire. Next-with-existing-count does not invent another one.
        var schedule=SimpleScheduleBuilder::simpleSchedule()
            .withRepeatCount(0)
            .withMisfireHandlingInstructionNextWithExistingCount();
        var trig=TriggerBuilder::newTrigger()
            .withIdentity("MT_" & createUUID(), "DEFAULT")
            .forJob(local.jk)
            .startNow()
            .withSchedule(schedule)
            .build();
        sched.scheduleJob(trig);
        log log=variables.logName type="debug" text="Quartz Scheduler: performing action [triggerJob] on job [#strName#]";
    }

    private function actionOnJob(string action,name,string group) {
        // name can be a JobJey object or a string
        var strName="";
        if(isSimpleValue(name)) {
            local.jk=new JobKey(name,group);
            var strName=name;
        }
        else {
            local.jk=name;
            try{var strName=jk.getName();}catch(ex) {}
        }
        var sched=variables.scheduler;
        if(isNull(sched)) throw "there is no scheduler initalized";
        var map = sched.getJobDetail(jk).getJobDataMap();
        sched[action](local.jk);

        log log=variables.logName type="debug" text="Quartz Scheduler: performing action [#action#] on job [#strName#]";

        return map;
	} 


	public string function pauseAllJobs() {
        var sched=variables.scheduler;
        if(isNull(sched)) throw "there is no scheduler initalized";
        sched.pauseAll();
	} 

    public string function resumeAllJobs() {
        var sched=variables.scheduler;
        if(isNull(sched)) throw "there is no scheduler initalized";
        var jobKeys=[:];
        loop array=getTriggers() item="local.trigger" {
            if(isPausedTriggerGroup(trigger.getKey().getGroup())) jobKeys[trigger.getJobKey().toString()]=trigger.getJobKey();
        }
        loop collection=jobKeys index="local.name" item="local.jobKey" {
            releasePausedTriggers(jobKey);
        }
        sched.resumeAll();
	}

    public boolean function deleteListener(name) {
        if(isNull(variables.scheduler)) return false;
        var manager=variables.scheduler.getListenerManager();
        var jobListener=manager.getJobListener(name);
        var triggerListener=manager.getTriggerListener(name);
        var target=!isNull(jobListener) ? jobListener : triggerListener;
        if (!isNull(target)) {
            var cfc=target.cfc?:target._toComponent();
            var path=getMetaData(cfc).fullname;
            if(!isNull(jobListener)) manager.removeJobListener(name);
            if(!isNull(triggerListener)) manager.removeTriggerListener(name);
            
            var listeners=configUntranslated.listeners?:nullValue();
            if(!isNull(listeners)) {
                for(var i=len(listeners);i>0;i--) {
                    if(listeners[i].component==path) {
                        arrayDeleteAt(listeners, i);
                        break;
                    }
                }
            }
            sync();
            return true;
        }
        return false;
	}

	public string function getState() {
        return variables.state;
	}

	/**
	 * checks if the given id belongs to the deploy watcher of the latest start() (LDEV-7227)
	 */
	public boolean function isCurrentWatcher(required string watcherId) {
        return compare(arguments.watcherId, variables.watcherId?:"")==0;
	}

	public static array function getStates() {
        if(isNull(static.states)) {
            try {
                local.names=[];
                loop array=org.quartz.Trigger$TriggerState::values() item="local.enum" {
                    arrayAppend(names, enum.name())
                }
                static.states=local.names;
            }
            catch(e) {
                static.states=["NONE","NORMAL","PAUSED","COMPLETE","ERROR","BLOCKED"];
            }
        }
        return static.states;
	}

    public function getListeners(boolean asStruct=false) {
        var listeners=asStruct?[:]:[];
        var seen={};
        if(!isNull(variables.scheduler)) {
            var manager=variables.scheduler.getListenerManager();
            loop array=manager.getJobListeners() item="local.listener" {
                if(isNull(listener) || listener.getName()==ManualRunListener::listenerName()) continue;
                var listenerName=listener.getName();
                seen[listenerName]=true;
                if(asStruct) listeners[listenerName]=listener;
                else arrayAppend(listeners, listener);
            }
            loop array=manager.getTriggerListeners() item="local.listener" {
                if(isNull(listener)) continue;
                var listenerName=listener.getName();
                if(structKeyExists(seen, listenerName)) continue;
                seen[listenerName]=true;
                if(asStruct) listeners[listenerName]=listener;
                else arrayAppend(listeners, listener);
            }
        }
        return listeners;
	}

    public function getTriggerListeners(boolean asStruct=false) {
        var listeners=asStruct?[:]:[];
        if(!isNull(variables.scheduler)) {
            var manager=variables.scheduler.getListenerManager();
            loop array=manager.getTriggerListeners() item="local.listener" {
                if(isNull(listener)) continue;
                if(asStruct) listeners[listener.getName()]=listener;
                else arrayAppend(listeners, listener);
            }
        }
        return listeners;
	}

    public function getConfig() {
        return variables.config?:{};
	}

    public function getJobs() { 
        var jobs = [];
        if(!isNull(variables.scheduler)) {
            loop collection=variables.scheduler.getJobKeys(GroupMatcher::anyGroup()) index="local.i" item="local.key" {
                var job=variables.scheduler.getJobDetail(key);
                if(!isNull(job)) arrayAppend(jobs, job);
            }
        }
        return jobs;
	}

    /**
     * the jobs currently executing on this node
     */
    public array function getRunningJobs() {
        var result = [];
        if(!isNull(variables.scheduler)) {
            loop array=variables.scheduler.getCurrentlyExecutingJobs() item="local.ctx" {
                var detail = ctx.getJobDetail();
                var entry = [:];
                entry["name"] = detail.getKey().getName();
                entry["group"] = detail.getKey().getGroup();
                entry["label"] = detail.getJobDataMap()["label"] ?: "";
                entry["fireInstanceId"] = ctx.getFireInstanceId();
                entry["fireTime"] = ctx.getFireTime();
                entry["runTimeMs"] = ctx.getJobRunTime();
                arrayAppend(result, entry);
            }
        }
        return result;
    }

    public function getTriggers() {
        var triggers = [];
        if(!isNull(variables.scheduler)) {
            loop collection=variables.scheduler.getTriggerKeys(GroupMatcher::anyGroup()) index="local.i" item="local.key" {
                var trigger=variables.scheduler.getTrigger(key);
                if(!isNull(trigger)) arrayAppend(triggers, trigger);
            }
        }
        return triggers;
    }

    /**
     * Event Gateway interface
     */
    public string function sendMessageInstance(struct data) {
        var action=data.action?:"undefined";
        if("state"==action) return getState();
        if("scheduler"==action) {
            setVariable(data.variable, this);
            return true;
        }
        if("reload"==action || "loadconfig"==action) {
            return loadConfig();
        }
        if("updatestore"==action) {
            // reject an invalid store before stopping, otherwise the scheduler stays stopped (LDEV-7225)
            validateStore(data.store?:"{}");
            stop();
            try {
                var res=Quartz::sendMessageStatic(variables.configFile, data,variables);
            }
            finally {
                start();
            }
            return res;
		}


		return Quartz::sendMessageStatic(variables.configFile, data,variables);
    }

	public static string function sendMessageStatic(string configFile,struct data, struct internalData=nullValue()) {
        var action=data.action?:"list";
		
		// load data 
		if(isNull(internalData)) {
			arguments.internalData=[:];
			_init(configFile,internalData);
		}
		// no instance means the scheduler is not running, same answer as QuartzGateway.getState() (LDEV-7224)
		if("state"==action) {
			return "stopped";
		}
		if("store"==action) {
			if("raw"==(data.type?:"raw")) return serializeJson(var:internalData.configUntranslated.store?:{},compact:false);
            return serializeJson(var:internalData.config.store?:{},compact:false);
		}
		if("updatestore"==action) {
            var strStore=data.store?:"{}";
			var store=validateStore(strStore);
            internalData.configUntranslated["store"]=store;
            // refresh resolved config so sendMessageInstance()'s start() uses the new store (LDEV-5300)
            internalData.config=resolveEnvVar(internalData.configUntranslated);
            internalData.configRaw=Quartz::store(configFile,internalData.configUntranslated);
            return strStore;
		}
		return "";
	}

	/**
	 * checks that a store definition is JSON of a struct and returns it, throws "store need to be a struct" otherwise (LDEV-7225)
	 */
	public static struct function validateStore(required string strStore) {
		try {
			var store=deserializeJSON(arguments.strStore);
		}
		catch(e) {
			throw "store need to be a struct";
		}
		if(!isStruct(store)) throw "store need to be a struct";
		return store;
	}

	/**
	 * describes a store value for log messages: its type, plus the value when it is a simple value
	 */
	public static string function describeStore(required any store) {
		if(isSimpleValue(arguments.store)) return "the string [#arguments.store#]";
		if(isArray(arguments.store)) return "an array";
		if(isQuery(arguments.store)) return "a query";
		return "a #getMetadata(arguments.store).type?:"value of another type"#";
	}

    public function getMetadata() {
        if(!isNull(variables.scheduler)) {
            return variables.scheduler.getMetaData();
        }
	}

    public function getConfigFile() {
        return variables.configFile;
	}

    /**
     * Gets the JobStore
     * @return The JobStore instance
     */
    public function getJobStore() {
        try {
            // Get the internal QuartzScheduler instance (sched field)
            var schedField = variables.scheduler.getClass().getDeclaredField("sched");
            schedField.setAccessible(true);
            var quartzScheduler = schedField.get(variables.scheduler);
            
            // Get the resources object
            var resourcesField = quartzScheduler.getClass().getDeclaredField("resources");
            resourcesField.setAccessible(true);
            var resources = resourcesField.get(quartzScheduler);
            
            return resources.getJobStore();
        }
        catch (any e) {
            log log=variables.logName type="error" text="Failed to get JobStore: #e.message#";
        }
        return nullValue();
    }

    public static function getInstance(string name="quartz-task") {
        var state=sendGatewayMessage(name, {
            "action":"state"
        });
        
        if(state!="running") {
            throw(
                type="Schedule.SchedulerNotRunning",
                message="Quartz Scheduler is not running",
                detail="Current state is [#state#]. The scheduler must be in 'running' state to perform operations. Please check the Lucee Administrator or event gateway configuration."
            );
        }
        
        var varName="quartzScheduler"&hash(createUniqueID(),"quick");

        // Temporarily set to server scope to retrieve the instance
        sendGatewayMessage(name, {
            "action":"scheduler",
            "variable":"server."&varName
        });
        
        var quartz=server[varName];
        structDelete(server, varName, false);
        
        return quartz;
    }
}