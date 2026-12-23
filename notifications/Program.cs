using System.Net.Http;
using System.Net.Http.Json;
using System.Windows;
using System.Windows.Controls;
using Windows.UI.Notifications;
using Windows.UI.Notifications.Management;

class Bridge : Window {
    readonly PasswordBox key = new();
    readonly TextBlock status = new() {TextWrapping=TextWrapping.Wrap, Margin=new Thickness(0,10,0,0)};
    readonly Button start = new() {Content="Allow and start",Margin=new Thickness(0,10,0,0)};
    readonly CancellationTokenSource stop = new();

    [STAThread] static void Main() => new Application().Run(new Bridge());
    Bridge() {
        Title="RemoteDesk notification sharing"; Width=450; Height=230;
        var panel=new StackPanel {Margin=new Thickness(16)};
        panel.Children.Add(new TextBlock {Text="Enter the code for your phone from Viewers. New Windows notifications will be shared until you close this window.",TextWrapping=TextWrapping.Wrap});
        panel.Children.Add(key); panel.Children.Add(start); panel.Children.Add(status); Content=panel;
        start.Click+=async (_,_)=>await Forward();
        Closed+=(_,_)=>stop.Cancel();
    }
    async Task Forward() {
        string code=key.Password.Trim();
        if(code.Length!=24){status.Text="Enter the 24-character code.";return;}
        start.IsEnabled=false;
        try {
            var listener=UserNotificationListener.Current;
            if(await listener.RequestAccessAsync()!=UserNotificationListenerAccessStatus.Allowed){
                status.Text="Windows notification access was declined.";return;
            }
            using var http=new HttpClient{Timeout=TimeSpan.FromSeconds(6)};
            http.DefaultRequestHeaders.Add("X-Notice-Key",code);
            var since=DateTimeOffset.Now;
            var seen=new HashSet<(uint,long)>();
            status.Text="Sharing new notifications. Close this window to stop.";
            while(!stop.IsCancellationRequested){
                if(listener.GetAccessStatus()!=UserNotificationListenerAccessStatus.Allowed){status.Text="Permission revoked.";break;}
                var items=await listener.GetNotificationsAsync(NotificationKinds.Toast);
                foreach(var item in items.OrderBy(x=>x.CreationTime)){
                    if(item.CreationTime<since || !seen.Add((item.Id,item.CreationTime.UtcTicks)))continue;
                    var binding=item.Notification.Visual.GetBinding(KnownNotificationBindings.ToastGeneric);
                    if(binding==null)continue;
                    string text=string.Join(" · ",binding.GetTextElements().Select(x=>x.Text));
                    if(string.IsNullOrWhiteSpace(text))continue;
                    string app=item.AppInfo.DisplayInfo.DisplayName;
                    using var response=await http.PostAsJsonAsync("http://127.0.0.1:5000/api/local-notice",
                        new {app,text=text[..Math.Min(320,text.Length)]},stop.Token);
                    if(!response.IsSuccessStatusCode){status.Text="Phone disconnected or code expired. Pair the helper again.";return;}
                }
                await Task.Delay(2000,stop.Token);
            }
        } catch(OperationCanceledException) when(stop.IsCancellationRequested) {}
          catch(Exception e){status.Text="Sharing stopped: "+e.Message;}
        finally {start.IsEnabled=true;}
    }
}
