"""Build an independent control manifest. INI uses numeric slots, including hidden items."""
from pathlib import Path
import json
out=Path(__file__).resolve().parents[1]/'Resources'
out.mkdir(exist_ok=True)
course=json.loads((out/'Course/course.json').read_text())
assert not (out/'RouteSim.ico').is_file(), 'Use the public tree, never overwrite a local resource pack'
nodes=[]
def node(kind,name,x=0,y=0,w=0,h=0,label='',items=None,**values):
    return dict(type='T'+kind,name=name,p=dict(Left=x,Top=y,Width=w,Height=h,Caption=label,**values),children=items or [])
def device(name,x,y,w,h,symbol,port=False,enabled=True):
    props={'Picture.Data':symbol+'.png'}
    if port:props.update(OnClick='SWAf1Click',Enabled=enabled)
    nodes.append(node('Image',name,x,y,w,h,**props))
for c in 'ACBDEF':
    y=48+64*(ord(c)-65)
    device('RO'+c,136,y,225,37,'router')
    for n,x in zip(['f0','f1','aux','console'],[177,220,279,300]):
        device('RO'+c+n,x,y+21,20,14,'rj',True,n!='aux')
    for j in range(2):device('RO'+c+'s'+str(j),195+64*j,y+5,37,12,'serial',True)
for i,c in enumerate('ABCDEF'):
    y=53+64*i
    device('SW'+c,384,y,221,33,'l3' if i>=4 else 'l2')
    for p in range(8):device('SW'+c+'f'+str(p+1),423+p*21,y+17,20,14,'rj',True)
def host(c):
    i=ord(c)-65
    return (616+56*(i//4),[184,248,304,360][i%4])
for c in 'EBFDCGH':device('PC'+c,*host(c),32,32,'host',True)
for i,c in enumerate('ABCDEF'):nodes.append(node('Label','LR'+c,136,32+i*64,45,14,'Router '+c))
for i,c in enumerate('ABCDEF'):nodes.append(node('Label','LS'+c,384,37+i*64,45,14,'Switch '+c))
for c in 'AEBFCGDH':
    x,y=host(c)
    nodes.append(node('Label','LP'+c,x+3,y+32,35,14,'Host '+c))
device('PCA',*host('A'),32,32,'host',True)
nodes += [node('Label','TFTP',616,168,24,14,'TFTP'),node('Label','Label1')]
device('PCI',616,88,113,67,'cloud',True)
for c in 'AEBFCGDH':
    x,y=host(c)
    nodes.append(node('Label','LP'+c+'i',x-8,y+48,4,13))
nodes.extend([node('Label','lpii',640,127,80,14),node('Label','lpi',624,81,17,13)])
device('ROG',136,431,225,37,'firewall')
nodes.append(node('Label','LRG',136,416,65,14,'Firewall'))
for n,x,y in [('s0',203,435),('console',300,452),('f0',177,452),('f1',220,452)]:
    device('ROG'+n,x,y,20,14,'rj',True)
device('ROGs1',259,436,37,12,'serial',True)
nodes.append(node('StatusBar','StatusBar1',0,528,792,19))
def note(c):nodes.append(node('Edit','Edit'+c,16,40+int(c,16)*16,65,15))
for c in '123456789':note(c)
tools=[]
hints='打开,保存,添加路由器,添加交换机,添加计算机,添加注释,缩短,加长,查看配置,基础练习,命令提示,使用说明,退出,上次操作,版本信息,隐藏工具栏,删除注释,更换注释底色,扩展练习,广域网练习'.split(',')
for x,i in [(9,1),(32,2),(55,14),(90,3),(113,4),(136,5),(169,6),(192,18),(215,17),(238,7),(261,8),(295,9),(318,10),(341,19),(364,20),(387,11),(421,15),(444,12),(672,16),(720,13)]:
    tools.append(node('SpeedButton','SpeedButton'+str(i),x,2,23,22,Hint=hints[i-1],**{'Glyph.Data':'tool'+str(i)+'.png'}))
for x in [0,78,159,284,410,467,665,695,743]:tools.append(node('ToolButton','sep'+str(x),x,2,5,22))
nodes.append(node('ToolBar','ToolBar1',0,0,792,26,items=tools))
for c in '0DABCEF':note(c)
nodes.append(node('CheckBox','CheckBox1',568,8,23,15,Hint='帮助方式'))
assert len(nodes)==163
menus=[]
for key,title,rows in [
    ('N1','文件操作(&F)','N2=清空视图 N16=清空配置 N29=- N5=上次操作 N3=装入文件 N30=- N4=保存文件 N6=退出'),
    ('N7','添加设备(&A)','N10=添加所有设备 N8=添加一个路由器 N9=添加一个交换机 N43=添加一个三层交换机 PC1=添加一个PC机 N33=添加一个防火墙 Internet1=添加Internet云图 N31=- N20=添加注释 N23=注释变大 N24=注释变小'),
    ('N25','显示状态(&V)','N12=显示配置信息 helpip1=显示主机IP helpip2=不显示主机IP N28=- N26=显示工具栏 N27=不显示工具栏'),
    ('N21','实验参考(&P)','N11=基本实验 N210=扩展实验 N36=- N19=命令提示 N211=广域网实验'),
    ('N42','理论学习(&S)',''),
    ('N22','作业操作(&E)','N14=显示作业内容 N35=- N15=提交作业到收件目录 N34=- aa1=计算测验得分 N39=模拟实验成绩汇总 N32=概念和实验成绩汇总'),
    ('N13','帮助(&H)','N41=使用说明 N17=常见错误 N37=- N18=版本信息')]:
    items=[node('MenuItem',k,label=v) for k,v in (t.split('=') for t in rows.split())]
    menus.append(node('MenuItem',key,label=title,items=items))
nodes.append(node('MainMenu','MainMenu1',items=menus))
forms={'main':node('main','main',0,0,800,600,'RouteSim Classic',nodes,OpenEdition=True)}
def memo(text,name='Memo1',width=640,height=480,font=14):
    return node('Memo',name,0,0,width,height,Align='alClient',ScrollBars='ssVertical',**{'Lines.Strings':text.splitlines(),'Font.Height':-font})
def form(k,title,body):
    name='Form'+str(k)
    forms[name]=node(name,name,0,0,680,572,title,body)
def book(k,title,tabs):
    sheets=[node('TabSheet','page'+str(i),label=t,items=[memo('\n'+s)]) for i,(t,s) in enumerate(tabs)]
    form(k,title,[node('PageControl','book',0,0,672,545,items=sheets,**{'Font.Height':-12})])
for k,dev,w,h,size in [(1,'router',592,682,14),(7,'switch',550,685,13),(13,'PC',432,603,13)]:
    content=[memo('',width=w,height=h,font=size)]
    if k==13:
        content.append(memo('ifconfig eth0 <address> netmask <mask>\nroute add default gw <gateway>\nroute del default gw <gateway>\nping <address>\ntelnet <address>\ninit 0','Memo3'))
    else:
        keywords=['>?\nenable\nexit','#show ?\nip route\nip interface brief\ninterfaces\nrunning-config\nstartup-config\naccess-lists\ncdp neighbors','#?\nconfigure terminal\ncopy running-config startup-config\nshow\nping\nexit','(config)#?\nhostname\ninterface\nline\nip\nrouter\naccess-list\nend','(config-if)#?\nno shutdown\nip address\nswitchport\nexit']
        content.append(memo('\n@\n'.join(dev+x for x in keywords)+'\n@','Memo4'))
    form(k,dev,content)
form(2,'图中设备IP地址',[memo('')])
form(3,'作业内容',[memo('')])
form(21,'命令提示',[memo('终端快捷键\n\n? 查看当前模式可用命令。Tab 补全。方向键回看历史。F3 清屏。\n\n路由器与交换机\n\nenable\nconfigure terminal\ninterface f0/0\nip address 192.168.20.1 255.255.255.0\nno shutdown\nend\nshow ip interface brief\nshow ip route\n\nLinux 主机\n\nroot 进入登录流程，模拟口令是 linux。\nifconfig eth0 192.168.20.2 netmask 255.255.255.0\nroute add default gw 192.168.20.1\nping 192.168.20.1')])
form(88,'配置示例',[memo('enable\nconfigure terminal\nhostname Lab\nend\nshow running-config')])
form(99,'常见错误',[memo('端口只有一端亮起时，检查另一端的接线、封装和启用状态。\n\n主机能到网关却到不了远端时，核对回程路由。标准 ACL 按源地址匹配，扩展 ACL 还可以区分目标和协议。\n\n对路由器自己的接口执行 ping 不能验证穿过设备时的地址转换。请改测另一侧的主机，并查看转换表。')])
lesson={key:r['title']+'\n\n'+r['question']+'\n\n'+r['guide'] for key,r in zip((2,3,5,8,9,10,11,12,14,15,17,18,19,20),course)}
lesson.update({
1:'初始化与访问控制\n\n在路由器特权模式执行 setup，依照提示为设备设置名称。用 show running-config 检查结果，再用 copy running-config startup-config 保存。修改名称后比较两个配置的差异。',
4:'模拟镜像传输\n\n将 PCA 接入以太网，为本端和路由器的相邻端口分配同一网段的地址。核对连通性后，在路由器特权模式下尝试 copy tftp: flash:。文件名只在模拟器内使用。',
6:'单臂路由与副地址\n\n为同一交换网络中的两台主机分配不同网段。路由器使用主地址及 secondary 地址分别作为两个网关。用 ping 检查主机间的往返路径。',
7:'子接口\n\n在交换机上创建两个 VLAN，将两个接入口分开。配置一条 802.1Q 干线。路由器使用 f0/0.1 和 f0/0.2 为各 VLAN 提供网关。比较封装编号一致与不一致时的结果。',
13:'三层交换\n\n在同一台三层交换机上划分两个 VLAN，分别建立虚接口。配置主机网关，在启用 ip routing 前后分别检查虚接口和远端主机的可达性。',
16:'交换机通道\n\n用四条物理链路连接两台交换机。将相同模式的接口加入相同编号的通道。通过 show etherchannel summary 检查成员状态，然后依次断开部分和全部链路。',
21:'点对点 OSPF\n\n给三台路由器的点对点链路分别分配不同的 /30 网段，一端提供时钟。在同一区域发布两端的回环地址。检查路由表中的 O 项和下一跳。',
22:'广播网段\n\n将三台路由器接到同一 VLAN，并给它们分配同网段地址。启动 OSPF，检查各自的远端网段及路径开销。',
23:'非广播网络\n\n分别检查子接口、邻居地址和区域号。在未启用广播的网络中，邻居关系需要显式配置。对照点对点链路分析路径。',
24:'PPP\n\n串口两端均设置 encapsulation ppp，保持时钟和地址不变。比较认证参数一致与不一致时的线路状态。',
25:'帧中继交换\n\n中间设备启用 frame-relay switching，两个串口配置对称的 DLCI 路由。检查端点间连通性，再撤销其中一个方向。',
26:'点到点帧中继\n\n在两端选择帧中继封装及本地 DLCI。核对对端地址、链路和映射关系。DLCI 只在本地链路上有效。',
27:'帧中继子接口\n\n将串口划分为逻辑子接口。为每条虚电路分配网段和标识，比较通过物理口和子接口转发时的差别。',
28:'BGP\n\n给两台相邻设备选择不同的模拟自治系统编号。配置 neighbor 和 remote-as 并发布本地网络，核对邻居与学习到的路由。'})
for k,title,lo,hi in [(22,'实验参考',1,13),(23,'扩展实验',13,21),(24,'广域网实验',21,29)]:
    book(k,title,[('实验'+str(i),lesson[i]) for i in range(lo,hi)])
book(8,'使用说明',[('实验成绩','在作业菜单打开评分标准，按实际配置评分。通过收件目录保存答卷，再从教师端复核。'),('综合成绩','选择含 name.txt 与各份成绩的目录。输入实验成绩权重，比较实验与理论分数。'),('基本操作','从添加设备菜单放置设备。先点设备端口，再点主机或另一端口。点击已接线端口可断线。双击机身打开终端。右键删除。\\n\\n⌘L 进入课程，⌘1 返回画板。⌘S 保存网络，⌘O 打开。⇧⌘S 导出当前窗口。'.replace('\\n','\n')),('练习方法','点击本步起点准备网络，手动录入命令，再按只做验证。运行本步会执行配置命令和所有检查。'),('关于','colorcard Mac复刻版\n\n可离线使用，无需注册。')])
book(9,'理论学习',[(name,course[i]['guide']) for name,i in [('主机地址',0),('二层交换',1),('路由',4),('ACL',6),('三层交换',8),('NAT',12),('防火墙',13)]])
(out/'forms.json').write_text(json.dumps(forms,ensure_ascii=False,indent=1)+'\n')
base=''.join(f'[SW{i}]\r\nvlan=1|\r\n1='+''.join(f'SW{i}f{p}|' for p in range(1,9))+'\r\n' for i in 'ABCDEF')
(out/'sim.ini').write_bytes(base.encode())
