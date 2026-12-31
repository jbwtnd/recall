using System;
using System.IO;
using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using System.Speech.Recognition;
using System.Web.Script.Serialization;
using System.Collections.Generic;
using System.Linq;
using System.Text;

class Recall : Form {
    readonly Process db = new Process();
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
    readonly TextBox query = new TextBox { Dock=DockStyle.Top };
    readonly Label status = new Label { Dock=DockStyle.Top, Height=40, Text="Paused · text only · Windows default microphone" };
    readonly Button toggle = new Button { Dock=DockStyle.Top, Height=46, Text="Start listening", BackColor=Color.RoyalBlue, ForeColor=Color.White, FlatStyle=FlatStyle.Flat };
    readonly Button earlier = new Button { Dock=DockStyle.Bottom, Height=36, Text="Show earlier" };
    readonly RichTextBox list = new RichTextBox { Dock=DockStyle.Fill,ReadOnly=true,DetectUrls=false,BorderStyle=BorderStyle.None,BackColor=Color.White };
    readonly NotifyIcon tray = new NotifyIcon { Icon=SystemIcons.Application,Text="Recall · paused" };
    SpeechRecognitionEngine speech;
    int offset;
    bool exit;
    readonly string helper = Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"recall-mcp.exe");

    object Call(string method, object args) {
        var data=Encoding.UTF8.GetBytes(json.Serialize(new {id=1,method=method,@params=args})+"\n"); db.StandardInput.BaseStream.Write(data,0,data.Length);
        db.StandardInput.Flush();
        var line=db.StandardOutput.ReadLine();
        if(line==null) throw new Exception("Storage unavailable. Reopen Recall.");
        var reply=json.Deserialize<Dictionary<string,object>>(line);
        if(!reply.ContainsKey("result")) throw new Exception("Storage request failed.");
        return reply["result"];
    }
    void LoadRows(bool more) {
        try {
            if(!more){list.Clear();offset=0;}
            var rows=((System.Collections.IEnumerable)Call("list",new {query=query.Text,offset=offset,limit=101})).Cast<Dictionary<string,object>>().ToArray();
            earlier.Visible=rows.Length>100;
            foreach(var r in rows.Take(100)) {
                var row=(Dictionary<string,object>)r;
                list.SelectionColor=Color.DimGray;
                list.AppendText(row["stamp"]+"\n");
                list.SelectionColor=Color.Black;
                if(row.ContainsKey("hit")){
                    list.AppendText((string)row["before"]);
                    list.SelectionColor=Color.RoyalBlue;
                    list.AppendText((string)row["hit"]);
                    list.SelectionColor=Color.Black;
                    list.AppendText((string)row["after"]);
                } else list.AppendText((string)row["text"]);
                list.AppendText("\n\n");offset++;
            }
            if(offset==0)list.Text=query.Text.Length==0?"Your transcripts will appear here.":"No matching words.";
            if(!more){list.Select(0,0);list.ScrollToCaret();}
        } catch(Exception e){status.Text=e.ToString();}
    }
    void Stop(){
        var old=speech;speech=null;
        if(old!=null){old.RecognizeAsyncCancel();old.Dispose();}
        toggle.Text="Start listening";tray.Text="Recall · paused";status.Text="Paused · Windows default microphone";
    }
    void Toggle(){
        if(speech!=null){Stop();return;}
        try{
            var info=SpeechRecognitionEngine.InstalledRecognizers().FirstOrDefault(x=>x.Culture.TwoLetterISOLanguageName=="en");
            if(info==null)throw new Exception("Install an English desktop speech recognition pack in Windows Language settings.");
            var engine=new SpeechRecognitionEngine(info);
            speech=engine;
            engine.LoadGrammar(new DictationGrammar());
            engine.SpeechRecognized+=(s,e)=>{
                var text=e.Result.Text;
                var time=e.Result.Audio==null?DateTime.Now:e.Result.Audio.StartTime;
                BeginInvoke(new Action(()=>{
                    try{
                        Call("save",new {stamp=time.ToString("yyyy-MM-dd HH:mm:ss"),text=text});
                        LoadRows(false);
                    }catch(Exception err){Stop();MessageBox.Show(err.Message);}
                }));
            };
            engine.RecognizeCompleted+=(s,e)=>BeginInvoke(new Action(()=>{
                if(speech==engine){Stop();status.Text=e.Error==null?"Listening ended":e.Error.Message;}
            }));
            engine.SetInputToDefaultAudioDevice();
            engine.RecognizeAsync(RecognizeMode.Multiple);
            toggle.Text="Pause";tray.Text="Recall · listening";status.Text="Listening · Windows default microphone · text only";
        }catch(Exception e){Stop();MessageBox.Show(e.Message,"Recall");}
    }
    public Recall(){
        Text="Recall";Width=600;Height=660;MinimumSize=new Size(440,420);
        Padding=new Padding(22);BackColor=Color.White;Font=new Font("Segoe UI",11);
        db.StartInfo=new ProcessStartInfo(helper,"--app"){UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,StandardOutputEncoding=new UTF8Encoding(false),CreateNoWindow=true};
        db.Start();
        Controls.Add(list);Controls.Add(earlier);Controls.Add(query);
        Controls.Add(new Label { Dock=DockStyle.Top, Height=42,Text="Search a word or phrase",TextAlign=ContentAlignment.BottomLeft });
        Controls.Add(toggle);Controls.Add(status);
        Controls.Add(new Label { Dock=DockStyle.Top,Height=55,Text="recall.",Font=new Font("Segoe UI",22,FontStyle.Bold)});
        query.TextChanged+=(s,e)=>LoadRows(false);
        earlier.Click+=(s,e)=>LoadRows(true);toggle.Click+=(s,e)=>Toggle();
        tray.ContextMenuStrip=new ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Open Recall",null,(s,e)=>{Show();Activate();});
        tray.ContextMenuStrip.Items.Add("Start / pause",null,(s,e)=>Toggle());
        tray.ContextMenuStrip.Items.Add("Copy MCP path",null,(s,e)=>Clipboard.SetText(helper));
        tray.ContextMenuStrip.Items.Add("Quit",null,(s,e)=>{exit=true;Close();});
        tray.DoubleClick+=(s,e)=>{Show();Activate();};tray.Visible=true;
        FormClosing+=(s,e)=>{
            if(!exit && e.CloseReason==CloseReason.UserClosing){e.Cancel=true;Hide();return;}
            Stop();tray.Dispose();db.StandardInput.Close();db.Dispose();
        };
        LoadRows(false);
    }
    [STAThread] static void Main(string[] args){
        try {
        Application.EnableVisualStyles();
        var window=new Recall();
        if(args.Contains("--test")){
            window.Call("save",new {stamp="2026-12-30 11:12:13",text="Cat catapult cat"});
            window.query.Text="cat";
            if(window.offset!=2) throw new Exception(window.status.Text+" count="+window.offset);
            window.db.StandardInput.Close();window.tray.Dispose();return;
        }
        Application.Run(window);
        }catch(Exception e){
            if(args.Contains("--test"))File.WriteAllText("error.log",e.ToString());
            else MessageBox.Show(e.Message,"Recall");
            Environment.Exit(1);
        }
    }
}
