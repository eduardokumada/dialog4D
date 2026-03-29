program Dialog4D_Demo;

uses
  System.StartUpCopy,
  FMX.Forms,
  UnitDialog4D_Demo in '..\examples\BasicDemo\UnitDialog4D_Demo.pas' {FormDialog4D_Demo},
  DialogService4D in '..\src\DialogService4D.pas',
  Dialog4D.Types in '..\src\Dialog4D.Types.pas',
  Dialog4D in '..\src\Dialog4D.pas',
  Dialog4D.TextProvider.Default in '..\src\Dialog4D.TextProvider.Default.pas',
  Dialog4D.Internal.Queue in '..\src\Dialog4D.Internal.Queue.pas',
  Dialog4D.Host.FMX in '..\src\Dialog4D.Host.FMX.pas',
  Dialog4D.Await in '..\src\Dialog4D.Await.pas',
  Dialog4D.Telemetry.Format in '..\src\Dialog4D.Telemetry.Format.pas';

{$R *.res}

begin
  ReportMemoryLeaksOnShutdown := True;
  Application.Initialize;
  Application.CreateForm(TFormDialog4D_Demo, FormDialog4D_Demo);
  Application.Run;
end.
