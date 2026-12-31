import SwiftUI
import Speech
import AVFoundation

struct Note: Codable, Identifiable {
    let id: Int
    let stamp, text: String
    let before, hit, after: String?
}
struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
final class Store {
    let process = Process(), input = Pipe(), output = Pipe()
    init() {
        process.executableURL = Bundle.main.url(forAuxiliaryExecutable: "recall-mcp")
        process.arguments = ["--app"]
        process.standardInput = input
        process.standardOutput = output
        try? process.run()
    }
    func call(_ method:String, _ params:[String:Any]) throws -> Data {
        let failure = Failure(message:"Storage unavailable. Check disk space and reopen Recall.")
        guard process.isRunning else { throw failure }
        var data = try JSONSerialization.data(withJSONObject:["method":method,"params":params,"id":1])
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf:data)
        var reply = Data()
        repeat {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { throw failure }
            reply.append(chunk)
        } while reply.last != 10
        guard let dict = try JSONSerialization.jsonObject(with:reply) as? [String:Any], let result = dict["result"] else {throw failure}
        return try JSONSerialization.data(withJSONObject:result,options:.fragmentsAllowed)
    }
}

final class BuiltInCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label:"Recall.builtInMic")
    private let format: AVAudioFormat
    private let stream: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?
    private let failure: () -> Void
    private var observations = [NSObjectProtocol]()

    static func microphone() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone], mediaType:.audio, position:.unspecified)
            .devices.first { $0.isConnected && UInt32(bitPattern:$0.transportType) == kAudioDeviceTransportTypeBuiltIn }
    }

    init(_ format: AVAudioFormat, _ stream: AsyncStream<AnalyzerInput>.Continuation, failure: @escaping () -> Void) throws {
        self.format = format
        self.stream = stream
        self.failure = failure
        super.init()
        guard let mic = Self.microphone() else {throw Failure(message:"Built-in microphone unavailable. Other inputs will stay untouched.")}
        let input = try AVCaptureDeviceInput(device:mic)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else {throw Failure(message:"Unable to open the built-in microphone.")}
        session.addInput(input)
        guard session.canAddOutput(output) else {throw Failure(message:"Unable to receive microphone audio.")}
        session.addOutput(output)
        output.setSampleBufferDelegate(self,queue:queue)
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification, AVCaptureSession.didStopRunningNotification] {
            observations.append(NotificationCenter.default.addObserver(forName:name,object:session,queue:nil){ _ in failure() })
        }
        observations.append(NotificationCenter.default.addObserver(forName:AVCaptureDevice.wasDisconnectedNotification,object:mic,queue:nil){ _ in failure() })
    }
    func stop() {
        observations.forEach { NotificationCenter.default.removeObserver($0) }
        observations.removeAll()
        session.stopRunning()
    }
    deinit { stop() }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let frames = sample.numSamples
        guard frames > 0, let desc = sample.formatDescription else {return}
        let source = AVAudioFormat(cmAudioFormatDescription:desc)
        guard let buffer = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:AVAudioFrameCount(frames)) else {failure();return}
        buffer.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(frames),into:buffer.mutableAudioBufferList) == noErr else {failure();return}
        if converter?.inputFormat != source {
            converter = AVAudioConverter(from:source,to:format)
            converter?.primeMethod = .none
        }
        guard let converter else {failure();return}
        let size = Double(buffer.frameLength)*format.sampleRate/source.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(size.rounded(.up))+64) else {failure();return}
        var used = false
        var err:NSError?
        let status = converter.convert(to:out,error:&err) { _, state in
            if used {state.pointee = .noDataNow;return nil}
            used = true
            state.pointee = .haveData
            return buffer
        }
        if status == .error {failure();return}
        if out.frameLength > 0, case .dropped = stream.yield(AnalyzerInput(buffer:out)) {failure()}
    }
}

@MainActor final class Journal: ObservableObject {
    let store = Store()
    @Published var moreAvailable = false
    @Published var rows = [Note]()
    struct Overview: Decodable {let lines:[String]}
    struct Context: Decodable {let text:String}
    @Published var section = 0 { didSet {query = ""} }
    @Published var selectedDay = Date() { didSet { refresh() } }
    @Published var summary = [String]()
    @Published var focus:Note?
    @Published var conversation = ""
    func show(_ row:Note){
        do{
            let data = try store.call("context",["id":row.id])
            conversation = try JSONDecoder().decode(Context.self,from:data).text
            focus = row
        }catch{self.error=error.localizedDescription}
    }
    func remove(_ row:Note){
        do{
            _ = try store.call("delete",["id":row.id])
            focus=nil
            refresh()
        }catch{self.error=error.localizedDescription}
    }
    @Published var query = "" { didSet { refresh() } }
    @Published var active = false
    @Published var busy = false
    @Published var error = ""
    @Published var status = "paused"
    var capture:BuiltInCapture?
    var analyzer:SpeechAnalyzer?
    var continuation:AsyncStream<AnalyzerInput>.Continuation?
    var reader:Task<Void,Never>?
    var generation = 0
    var restart = false
    let formatter:DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
    init(){refresh()}
    func refresh(more:Bool = false){
        do {
            let day = section == 1 || !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "" : String(formatter.string(from:section == 0 ? Date() : selectedDay).prefix(10))
            if !more {
                if day.isEmpty {summary=[]}
                else {
                    let overview=try store.call("overview",["day":day])
                    summary=try JSONDecoder().decode(Overview.self,from:overview).lines
                }
            }
            let data = try store.call("list",["from":day,"to":day,"query":query,"offset":more ? rows.count : 0,"limit":101])
            let result = try JSONDecoder().decode([Note].self,from:data)
            moreAvailable = result.count > 100
            rows = (more ? rows : []) + Array(result.prefix(100))
        } catch {self.error = error.localizedDescription}
    }
    func toggle(){
        if busy {return}
        if active { stop();return }
        busy = true
        status = "preparing on-device speech…"
        error = ""
        Task {
            defer {busy = false}
            do {
                guard await AVCaptureDevice.requestAccess(for:.audio) else {throw Failure(message:"Allow Recall in System Settings → Privacy & Security → Microphone.")}
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:"en-US")) else {throw Failure(message:"English transcription unavailable.")}
                var preset = SpeechTranscriber.Preset.transcription
                preset.attributeOptions.insert(.audioTimeRange)
                let module = SpeechTranscriber(locale:locale,preset:preset)
                if let request = try await AssetInventory.assetInstallationRequest(supporting:[module]) {
                    status = "downloading English speech model…"
                    try await request.downloadAndInstall()
                }
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]) else {throw Failure(message:"No supported speech format.")}
                let analyzer = SpeechAnalyzer(modules:[module])
                let (stream,feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(150))
                generation += 1
                let token = generation
                let capture = try BuiltInCapture(format,feed) { [weak owner = self] in
                    DispatchQueue.main.async {
                        guard let owner, owner.generation == token else {return}
                        owner.stop("Built-in mic interrupted. Please restart listening.")
                    }
                }
                try await analyzer.start(inputSequence:stream)
                let start = Date()
                capture.session.startRunning()
                guard capture.session.isRunning else {
                    feed.finish()
                    throw Failure(message:"Built-in microphone unavailable.")
                }
                self.capture = capture
                self.analyzer = analyzer
                continuation = feed
                active = true
                status = "listening"
                reader = Task {
                    do {
                        for try await result in module.results where result.isFinal {
                            guard token == generation else {return}
                            let text = String(result.text.characters)
                            if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {continue}
                            let time = start.addingTimeInterval(result.range.start.seconds)
                            var marks = [[Any]]()
                            var offset = 0
                            for run in result.text.runs {
                                let end = offset + String(result.text[run.range].characters).utf8.count
                                if let range = run.audioTimeRange, range.start.seconds.isFinite {
                                    marks.append([offset,end,formatter.string(from:start.addingTimeInterval(range.start.seconds))])
                                }
                                offset = end
                            }
                            _ = try store.call("save",["marks":marks,"text":text,"stamp":formatter.string(from:time)])
                            refresh()
                        }
                        if token == generation && active {stop("Speech recognition ended. Please restart listening.")}
                    } catch {if token == generation {self.error = error.localizedDescription;stop()}}
                }
            } catch {self.error = error.localizedDescription;status = "paused"}
        }
    }
    func stop(_ message:String = ""){
        guard active else {return}
        if !message.isEmpty {error = message}
        active = false
        busy = true
        status = "finishing…"
        capture?.stop()
        continuation?.finish()
        let token = generation
        let currentAnalyzer = analyzer
        let currentReader = reader
        func reset() {
            generation += 1
            capture = nil; analyzer = nil; reader = nil; continuation = nil
            status = "paused";busy = false
            if restart {restart = false;toggle()}
        }
        let timeout = Task {
            do {try await Task.sleep(for:.seconds(5))} catch {return}
            guard token == generation else {return}
            currentReader?.cancel()
            error = "Stopped. The last unfinished phrase may be missing."
            reset()
            await currentAnalyzer?.cancelAndFinishNow()
        }
        Task {
            do {try await currentAnalyzer?.finalizeAndFinishThroughEndOfInput()}
            catch {
                guard token == generation else {return}
                self.error = error.localizedDescription
                currentReader?.cancel()
            }
            await currentReader?.value
            guard token == generation else {return}
            timeout.cancel()
            reset()
        }
    }
}

struct Home:View {
    @ObservedObject var journal:Journal
    @State private var confirmRemoval = false
    @State private var showCalendar = false
    private var dashboard: some View {
        VStack(alignment:.leading,spacing:12){
            ForEach(Array(journal.summary.enumerated()),id: \.offset){ i,line in
                Text(line).font(i==0 ? .headline : .callout).foregroundStyle(i==0 ? Color.primary : Color.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background(Color.blue.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
    }
    private func detail(_ note:Note)->some View {
        VStack(alignment:.leading,spacing:16){
            Text("conversation").font(.title2.bold())
            Text("Two minutes either side · ▶ marks the selected segment").foregroundStyle(.secondary)
            ScrollView {Text(journal.conversation).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
            HStack{
                Button("Delete marked segment",role:.destructive){confirmRemoval=true}
                Spacer()
                Button("Done"){journal.focus=nil}.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:480,height:450)
        .confirmationDialog("Permanently delete the marked segment?",isPresented:$confirmRemoval,titleVisibility:.visible){
            Button("Delete segment",role:.destructive){journal.remove(note)}
        }
    }
    var body:some View {
        VStack(spacing:20) {
            HStack {
                VStack(alignment:.leading,spacing:6){
                    Label("recall.",systemImage:"waveform").font(.system(size:28,weight:.bold,design:.rounded))
                    Text(journal.status+" · built-in mic · text only").foregroundStyle(.secondary)
                }
                Spacer()
                Button { journal.toggle() } label:{
                    Label(journal.active ? "pause" : "start listening",systemImage:journal.active ? "pause.fill":"mic.fill")
                        .font(.headline).foregroundStyle(.white).padding(.horizontal,18).padding(.vertical,12)
                        .background(journal.active ? Color.red : Color.blue,in:Capsule())
                }.buttonStyle(.plain).disabled(journal.busy)
            }
            if !journal.error.isEmpty {Text(journal.error).foregroundStyle(.red).textSelection(.enabled)}
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("search a word or phrase",text:$journal.query).textFieldStyle(.plain)
                if !journal.query.isEmpty {Button {journal.query=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
            }.font(.system(size:15)).padding(14).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
            Picker("Browse",selection:$journal.section){
                Text("Today").tag(0)
                Text("Timeline").tag(1)
                Text("Calendar").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if journal.section == 2 && journal.query.isEmpty {
                HStack {
                    Button {journal.selectedDay=Calendar.current.date(byAdding:.day,value:-1,to:journal.selectedDay)!} label:{Image(systemName:"chevron.left")}
                    Button(journal.selectedDay.formatted(date:.long,time:.omitted)){showCalendar=true}.popover(isPresented:$showCalendar){DatePicker("Day",selection:$journal.selectedDay,displayedComponents:.date).datePickerStyle(.graphical).labelsHidden().padding()}
                    Button {journal.selectedDay=Calendar.current.date(byAdding:.day,value:1,to:journal.selectedDay)!} label:{Image(systemName:"chevron.right")}
                }
            }
            if journal.rows.isEmpty {
                Spacer()
                VStack(spacing:12) {
                    Image(systemName:journal.query.isEmpty ? "waveform.circle.fill":"magnifyingglass").font(.system(size:52)).foregroundStyle(.blue)
                    Text(journal.query.isEmpty ? (journal.active ? "listening for speech…" : "your words, by date") : "no matching words").font(.title2.bold())
                    Text(journal.query.isEmpty ? "Speech near your Mac appears here as text.\nOnly listen when everyone agrees." : "Try fewer words.").foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:14){
                        if !journal.summary.isEmpty {dashboard}
                        if !journal.query.isEmpty {
                            Text(String(journal.rows.count) + (journal.moreAvailable ? "+" : "") + (journal.rows.count == 1 ? " occurrence" : " occurrences") + " · newest first").font(.headline)
                        }
                        ForEach(Array(journal.rows.enumerated()),id: \.offset){ _,row in
                            VStack(alignment:.leading,spacing:6){
                            HStack{Text(row.stamp).font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName:"chevron.right").foregroundStyle(.tertiary)
                            }
                            (Text(row.before ?? row.text) + Text(row.hit ?? "").bold().foregroundColor(.blue) + Text(row.after ?? "")).font(.system(size:15)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                            }.contentShape(Rectangle()).onTapGesture {journal.show(row)}
                            Divider()
                        }
                        if journal.moreAvailable {Button("Show earlier"){journal.refresh(more:true)}}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            HStack {
                Label("on this Mac",systemImage:"lock").foregroundStyle(.secondary)
                Spacer()
                Button("copy MCP path"){
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Bundle.main.url(forAuxiliaryExecutable:"recall-mcp")!.path,forType:.string)
                }.buttonStyle(.link)
            }.font(.callout)
        }.padding(26).frame(minWidth:470,minHeight:550).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:24)).padding(14)
        .sheet(item:$journal.focus){note in detail(note)}
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)){ _ in journal.refresh() }
    }
}
@main struct RecallApp:App {
    @StateObject var j = Journal()
    @Environment(\.openWindow) var open
    var body:some Scene {
        Window("Recall",id:"home"){
            Home(journal:j)
        }.defaultSize(width:620,height:730).windowStyle(.hiddenTitleBar)
        MenuBarExtra {
            Button("Open Recall"){open(id:"home");NSApp.activate(ignoringOtherApps:true)}
            Button(j.active ? "Pause" : "Start listening"){j.toggle()}.disabled(j.busy)
            Divider()
            Button("Quit Recall"){NSApp.terminate(nil)}.disabled(j.active || j.busy)
        } label:{
            Image(systemName:j.active ? "waveform.circle.fill":"waveform.circle")
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)){_ in
                    if j.active {j.stop(); sleeping = true}
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)){_ in
                    if sleeping {sleeping = false;if j.busy {j.restart = true} else {j.toggle()}}
                }
        }
    }
    @State var sleeping = false
}
