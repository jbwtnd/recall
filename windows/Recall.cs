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
    readonly ComboBox view=new ComboBox{Dock=DockStyle.Top,DropDownStyle=ComboBoxStyle.DropDownList};
    readonly DateTimePicker calendar=new DateTimePicker{Dock=DockStyle.Top};
    readonly Dictionary<int,int> anchors=new Dictionary<int,int>();
    void ContextAtCursor(){
        int position=list.SelectionStart;
        var keys=anchors.Keys.Where(k=>k<=position).ToArray();
        if(keys.Length==0)return;
        int id=anchors[keys.Max()];
        var info=(Dictionary<string,object>)Call("context",new {id=id});
        using(var dialog=new Form{Text="Conversation · two minutes either side",Width=560,Height=490,StartPosition=FormStartPosition.CenterParent}){
            var remove=new Button{Text="Delete selected transcript segment",Dock=DockStyle.Bottom,Height=38};
            remove.Click+=(s,e)=>{
                if(MessageBox.Show("Permanently delete the marked segment?","Recall",MessageBoxButtons.YesNo)==DialogResult.Yes){
                    Call("delete",new {id=id});dialog.Close();LoadRows(false);
                }
            };
            dialog.Controls.Add(new RichTextBox{Dock=DockStyle.Fill,Text=(string)info["text"],Font=Font,ReadOnly=true,DetectUrls=false});
            dialog.Controls.Add(remove);
            dialog.ShowDialog(this);
        }
    }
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
            bool daily=view.SelectedIndex!=1 && query.Text.Trim().Length==0;
            calendar.Visible=view.SelectedIndex==2 && daily;
            string day=daily?(view.SelectedIndex==0?DateTime.Today:calendar.Value).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture):"";
            if(!more){
                list.Clear();offset=0;anchors.Clear();
                if(daily){
                    var overview=(Dictionary<string,object>)Call("overview",new {day=day});
                    foreach(var line in (System.Collections.IEnumerable)overview["lines"]){
                        list.SelectionColor=Color.MidnightBlue;list.AppendText(line+"\n\n");
                    }
                }
            }
            var rows=((System.Collections.IEnumerable)Call("list",new {query=query.Text,from=day,to=day,offset=offset,limit=101})).Cast<Dictionary<string,object>>().ToArray();
            earlier.Visible=rows.Length>100;
            foreach(var r in rows.Take(100)) {
                var row=(Dictionary<string,object>)r;
                anchors[list.TextLength]=Convert.ToInt32(row["id"]);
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
            if(offset==0)list.Text+=query.Text.Length==0?"Your transcripts will appear here.":"No matching words.";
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
                        Call("save",new {stamp=time.ToString("yyyy-MM-dd HH:mm:ss",System.Globalization.CultureInfo.InvariantCulture),text=text});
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
        view.Items.AddRange(new object[]{"Today","Timeline","Calendar"});
        view.SelectedIndex=0;
        Controls.Add(calendar);Controls.Add(view);
        view.SelectedIndexChanged+=(s,e)=>{query.Clear();LoadRows(false);};
        calendar.ValueChanged+=(s,e)=>LoadRows(false);
        list.MouseClick+=(s,e)=>{if(e.Button==MouseButtons.Left && list.SelectionLength==0)ContextAtCursor();};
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
            var details=(Dictionary<string,object>)window.Call("context",new {id=1});
            if(!details["text"].ToString().Contains("catapult"))throw new Exception("Context missing");
            var stats=(Dictionary<string,object>)window.Call("overview",new {day="2026-12-30"});
            if(!window.json.Serialize(stats).Contains("3 words"))throw new Exception("Stats missing");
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
