{ Part of NsfwBox - https://github.com/Kisspeace/NsfwBox }
{ xhamster.com scraper.                                    }
{                                                          }
{ xhamster pages carry their data as JSON in a script:     }
{   <script id="initials-script">window.initials={...};    }
{ Listing / search pages hold arrays named                 }
{ "videoThumbProps"; video pages hold "videoModel",        }
{ "xplayerSettings.sources" and "videoTagsComponent".      }
{ If that JSON is missing, a plain HTML fallback is used.  }
unit XHamster.Scraper;

interface

uses
  System.SysUtils, System.Classes, System.JSON, System.NetEncoding,
  System.RegularExpressions, System.Generics.Collections,
  System.Generics.Defaults, System.Net.URLClient, System.Net.HttpClient,
  System.Net.HttpClientComponent;

const
  XHAMSTER_HOST = 'https://xhamster.com';

type

  TXHamsterListKind = (
    XhSearch,   { Search by text. Empty text = newest videos. }
    XhNewest,   { Newest videos. }
    XhBest,     { Best videos. }
    XhCategory  { Category by slug, e.g. "amateur". }
  );

  TXHamsterVideo = record
    Id: string;
    Title: string;
    PageUrl: string;
    ThumbnailUrl: string;
    Duration: integer; { seconds }
    AuthorName: string;
    AuthorUrl: string;
    Tags: TArray<string>;
    ContentUrls: TArray<string>; { best quality first; filled by FetchFull }
    function IsFull: boolean;
  end;

  TXHamsterVideoAr = TArray<TXHamsterVideo>;

  TXHamsterScraper = class(TObject)
    private
      FClient: TNetHTTPClient;
      FHost: string;
      function GetHtml(const AUrl: string): string;
      function MakeListUrl(const AQuery: string; APage: integer;
        AKind: TXHamsterListKind): string;
    public
      { Returns the videos of one listing / search page. }
      function Search(const AQuery: string; APage: integer;
        AKind: TXHamsterListKind): TXHamsterVideoAr;
      { Loads the video page and fills ContentUrls, Tags, author. }
      procedure FetchFull(var AVideo: TXHamsterVideo);
      property Client: TNetHTTPClient read FClient;
      property Host: string read FHost write FHost;
      constructor Create;
      destructor Destroy; override;
  end;

  { Parsing, public so they can be tested without network. }
  function XhExtractInitials(const AHtml: string): TJSONValue;
  function XhParseList(const AHtml: string): TXHamsterVideoAr;
  procedure XhParseVideoPage(const AHtml: string; var AVideo: TXHamsterVideo);

implementation

{ Helpers ---------------------------------------------------------- }

function JStr(AObj: TJSONObject; const ANames: array of string): string;
var
  LName: string;
  LVal: TJSONValue;
begin
  Result := '';
  if not Assigned(AObj) then Exit;
  for LName in ANames do
  begin
    LVal := AObj.Values[LName];
    if Assigned(LVal) and not (LVal is TJSONNull)
    and not (LVal is TJSONObject) and not (LVal is TJSONArray) then
    begin
      Result := LVal.Value;
      if not Result.IsEmpty then Exit;
    end;
  end;
end;

function JObj(AObj: TJSONObject; const AName: string): TJSONObject;
var
  LVal: TJSONValue;
begin
  Result := nil;
  if not Assigned(AObj) then Exit;
  LVal := AObj.Values[AName];
  if LVal is TJSONObject then
    Result := TJSONObject(LVal);
end;

function JArr(AObj: TJSONObject; const AName: string): TJSONArray;
var
  LVal: TJSONValue;
begin
  Result := nil;
  if not Assigned(AObj) then Exit;
  LVal := AObj.Values[AName];
  if LVal is TJSONArray then
    Result := TJSONArray(LVal);
end;

function AbsUrl(const AUrl: string): string;
begin
  Result := AUrl.Trim;
  if Result.StartsWith('//') then
    Result := 'https:' + Result
  else if Result.StartsWith('/') then
    Result := XHAMSTER_HOST + Result;
end;

function IdFromPageUrl(const AUrl: string): string;
var
  LPath: string;
  P: integer;
begin
  { https://xhamster.com/videos/some-title-xhAbC12 -> xhAbC12 }
  LPath := AUrl;
  P := LPath.IndexOf('?');
  if P >= 0 then LPath := LPath.Substring(0, P);
  LPath := LPath.TrimRight(['/']);
  P := LPath.LastIndexOf('-');
  if P >= 0 then
    Result := LPath.Substring(P + 1)
  else begin
    P := LPath.LastIndexOf('/');
    Result := LPath.Substring(P + 1);
  end;
end;

function QualityNum(const AQuality: string): integer;
var
  LDigits: string;
  C: Char;
begin
  { '1080p' -> 1080, 'auto' -> 0 }
  LDigits := '';
  for C in AQuality do
    if CharInSet(C, ['0'..'9']) then LDigits := LDigits + C
    else if not LDigits.IsEmpty then Break;
  Result := StrToIntDef(LDigits, 0);
end;

procedure AddUnique(var AArr: TArray<string>; const AValue: string);
var
  S: string;
begin
  if AValue.IsEmpty then Exit;
  for S in AArr do
    if SameText(S, AValue) then Exit;
  AArr := AArr + [AValue];
end;

function ThumbFromJson(AObj: TJSONObject; out AVideo: TXHamsterVideo): boolean;
var
  LLanding, LAuthor: TJSONObject;
begin
  AVideo := Default(TXHamsterVideo);
  AVideo.PageUrl := AbsUrl(JStr(AObj, ['pageURL', 'pageUrl', 'url']));
  Result := AVideo.PageUrl.Contains('/videos/');
  if not Result then Exit;

  AVideo.Id := JStr(AObj, ['id', 'idHashSlug']);
  if AVideo.Id.IsEmpty then
    AVideo.Id := IdFromPageUrl(AVideo.PageUrl);
  AVideo.Title := JStr(AObj, ['title', 'name']);
  AVideo.ThumbnailUrl := AbsUrl(JStr(AObj, ['thumbURL', 'imageURL', 'thumbUrl', 'imageUrl']));
  AVideo.Duration := StrToIntDef(JStr(AObj, ['duration']), 0);

  LLanding := JObj(AObj, 'landing');
  LAuthor := JObj(AObj, 'author');
  if Assigned(LLanding) then
  begin
    AVideo.AuthorName := JStr(LLanding, ['name', 'displayName']);
    AVideo.AuthorUrl := AbsUrl(JStr(LLanding, ['link', 'pageURL', 'url']));
  end;
  if AVideo.AuthorName.IsEmpty and Assigned(LAuthor) then
  begin
    AVideo.AuthorName := JStr(LAuthor, ['name', 'displayName']);
    AVideo.AuthorUrl := AbsUrl(JStr(LAuthor, ['pageURL', 'link', 'url']));
  end;
end;

{ Walks the whole JSON tree and calls AProc for each array that sits
  under a key named AKey. }
procedure WalkForKey(AValue: TJSONValue; const AKey: string;
  AProc: TProc<TJSONArray>);
var
  LPair: TJSONPair;
  LItem: TJSONValue;
begin
  if AValue is TJSONObject then
  begin
    for LPair in TJSONObject(AValue) do
    begin
      if SameText(LPair.JsonString.Value, AKey) and (LPair.JsonValue is TJSONArray) then
        AProc(TJSONArray(LPair.JsonValue))
      else
        WalkForKey(LPair.JsonValue, AKey, AProc);
    end;
  end
  else if AValue is TJSONArray then
  begin
    for LItem in TJSONArray(AValue) do
      WalkForKey(LItem, AKey, AProc);
  end;
end;

{ Parsing ---------------------------------------------------------- }

function XhExtractInitials(const AHtml: string): TJSONValue;
var
  LStart, LBrace, LEnd: integer;
  LJson: string;
begin
  Result := nil;
  LStart := AHtml.IndexOf('window.initials=');
  if LStart < 0 then
    LStart := AHtml.IndexOf('window.initials =');
  if LStart < 0 then
    LStart := AHtml.IndexOf('window.initials');
  if LStart < 0 then Exit;
  LBrace := AHtml.IndexOf('{', LStart);
  if LBrace < 0 then Exit;
  LEnd := AHtml.IndexOf('</script>', LBrace);
  if LEnd < 0 then Exit;

  LJson := AHtml.Substring(LBrace, LEnd - LBrace).Trim;
  while LJson.EndsWith(';') do
    LJson := LJson.Substring(0, LJson.Length - 1).TrimRight;

  try
    Result := TJSONObject.ParseJSONValue(LJson, False, False);
  except
    Result := nil;
  end;
end;

function ParseListHtmlFallback(const AHtml: string): TXHamsterVideoAr;
var
  LMatch: TMatch;
  LVideo: TXHamsterVideo;
  LSeen: TList<string>;
begin
  { Each thumb looks roughly like:
    <a class="video-thumb__image-container ..." href="https://xhamster.com/videos/...">
      <img class="thumb-image-container__image" src="..." alt="title"> }
  Result := [];
  LSeen := TList<string>.Create;
  try
    for LMatch in TRegEx.Matches(AHtml,
      '<a[^>]+href="(https?://[^"]*/videos/[^"]+)"[^>]*>\s*(?:<[^>]+>\s*)*?<img[^>]+?src="([^"]+)"[^>]*?(?:alt="([^"]*)")?',
      [roIgnoreCase]) do
    begin
      LVideo := Default(TXHamsterVideo);
      LVideo.PageUrl := TNetEncoding.HTML.Decode(LMatch.Groups[1].Value);
      if LSeen.Contains(LVideo.PageUrl) then Continue;
      LSeen.Add(LVideo.PageUrl);
      LVideo.ThumbnailUrl := TNetEncoding.HTML.Decode(LMatch.Groups[2].Value);
      if LMatch.Groups.Count > 3 then
        LVideo.Title := TNetEncoding.HTML.Decode(LMatch.Groups[3].Value);
      LVideo.Id := IdFromPageUrl(LVideo.PageUrl);
      Result := Result + [LVideo];
    end;
  finally
    LSeen.Free;
  end;
end;

function XhParseList(const AHtml: string): TXHamsterVideoAr;
var
  LRoot: TJSONValue;
  LList: TXHamsterVideoAr;
  LSeen: TList<string>;
begin
  Result := [];
  LRoot := XhExtractInitials(AHtml);
  if Assigned(LRoot) then
  begin
    LList := [];
    LSeen := TList<string>.Create;
    try
      WalkForKey(LRoot, 'videoThumbProps',
        procedure(AArr: TJSONArray)
        var
          LItem: TJSONValue;
          LVideo: TXHamsterVideo;
        begin
          for LItem in AArr do
          begin
            if not (LItem is TJSONObject) then Continue;
            if not ThumbFromJson(TJSONObject(LItem), LVideo) then Continue;
            if LSeen.Contains(LVideo.PageUrl) then Continue;
            LSeen.Add(LVideo.PageUrl);
            LList := LList + [LVideo];
          end;
        end);
      Result := LList;
    finally
      LSeen.Free;
      LRoot.Free;
    end;
  end;

  if Length(Result) = 0 then
    Result := ParseListHtmlFallback(AHtml);
end;

type
  TSrc = record
    Quality: integer;
    Url: string;
  end;

procedure XhParseVideoPage(const AHtml: string; var AVideo: TXHamsterVideo);
var
  LRoot: TJSONValue;
  LRootObj, LModel, LAuthor, LPlayer, LSources, LStandard, LHls, LH264Hls,
  LTagsComp: TJSONObject;
  LH264, LTagArr: TJSONArray;
  LAddTags: TProc<TJSONArray>;
  LItem: TJSONValue;
  LSrcs: TList<TSrc>;
  LSrc: TSrc;
  LUrls, LTags: TArray<string>;
  LMatch: TMatch;
begin
  LUrls := [];
  LTags := [];
  LRoot := XhExtractInitials(AHtml);
  try
    if LRoot is TJSONObject then
    begin
      LRootObj := TJSONObject(LRoot);

      { Video info }
      LModel := JObj(LRootObj, 'videoModel');
      if Assigned(LModel) then
      begin
        if AVideo.Title.IsEmpty then
          AVideo.Title := JStr(LModel, ['title']);
        if AVideo.ThumbnailUrl.IsEmpty then
          AVideo.ThumbnailUrl := AbsUrl(JStr(LModel, ['thumbURL', 'imageURL']));
        if AVideo.Duration = 0 then
          AVideo.Duration := StrToIntDef(JStr(LModel, ['duration']), 0);
        LAuthor := JObj(LModel, 'author');
        if Assigned(LAuthor) and AVideo.AuthorName.IsEmpty then
        begin
          AVideo.AuthorName := JStr(LAuthor, ['name', 'displayName']);
          AVideo.AuthorUrl := AbsUrl(JStr(LAuthor, ['pageURL', 'link', 'url']));
        end;
      end;

      { Video files: mp4 first (best quality first), then HLS }
      LPlayer := JObj(LRootObj, 'xplayerSettings');
      LSources := JObj(LPlayer, 'sources');
      LStandard := JObj(LSources, 'standard');
      LH264 := JArr(LStandard, 'h264');
      if Assigned(LH264) then
      begin
        LSrcs := TList<TSrc>.Create;
        try
          for LItem in LH264 do
          begin
            if not (LItem is TJSONObject) then Continue;
            LSrc.Url := AbsUrl(JStr(TJSONObject(LItem), ['url', 'fallback']));
            LSrc.Quality := QualityNum(JStr(TJSONObject(LItem), ['quality', 'label']));
            if (LSrc.Quality > 0) and not LSrc.Url.IsEmpty then
              LSrcs.Add(LSrc);
          end;
          LSrcs.Sort(TComparer<TSrc>.Construct(
            function(const A, B: TSrc): integer
            begin
              Result := B.Quality - A.Quality;
            end));
          for LSrc in LSrcs do
            AddUnique(LUrls, LSrc.Url);
        finally
          LSrcs.Free;
        end;
      end;

      LHls := JObj(LSources, 'hls');
      LH264Hls := JObj(LHls, 'h264');
      if Assigned(LH264Hls) then
        AddUnique(LUrls, AbsUrl(JStr(LH264Hls, ['url', 'fallback'])));
      AddUnique(LUrls, AbsUrl(JStr(LHls, ['url'])));

      { Tags: prefer the video's own tag block, else any "tags" array }
      LAddTags :=
        procedure(AArr: TJSONArray)
        var
          LTag: TJSONValue;
          LName: string;
        begin
          for LTag in AArr do
          begin
            if LTag is TJSONObject then
              LName := JStr(TJSONObject(LTag), ['name', 'title'])
            else if LTag is TJSONString then
              LName := LTag.Value
            else
              LName := '';
            AddUnique(LTags, LName.Trim);
          end;
        end;

      LTagsComp := JObj(LRootObj, 'videoTagsComponent');
      LTagArr := JArr(LTagsComp, 'tags');
      if Assigned(LTagArr) then
        LAddTags(LTagArr)
      else if Assigned(LModel) and Assigned(JArr(LModel, 'tags')) then
        LAddTags(JArr(LModel, 'tags'))
      else
        WalkForKey(LRoot, 'tags', LAddTags);
    end;
  finally
    LRoot.Free;
  end;

  { Fallback: any .mp4 / .m3u8 links in the raw page }
  if Length(LUrls) = 0 then
  begin
    for LMatch in TRegEx.Matches(AHtml, 'https?:(?:\\?/){2}[^"''\s<>]+?\.mp4[^"''\s<>]*') do
      AddUnique(LUrls, LMatch.Value.Replace('\/', '/'));
    for LMatch in TRegEx.Matches(AHtml, 'https?:(?:\\?/){2}[^"''\s<>]+?\.m3u8[^"''\s<>]*') do
      AddUnique(LUrls, LMatch.Value.Replace('\/', '/'));
  end;

  AVideo.ContentUrls := LUrls;
  if Length(LTags) > 0 then
    AVideo.Tags := LTags;
end;

{ TXHamsterVideo --------------------------------------------------- }

function TXHamsterVideo.IsFull: boolean;
begin
  Result := Length(ContentUrls) > 0;
end;

{ TXHamsterScraper ------------------------------------------------- }

constructor TXHamsterScraper.Create;
begin
  inherited;
  FHost := XHAMSTER_HOST;
  FClient := TNetHTTPClient.Create(nil);
  FClient.UserAgent := 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36';
  FClient.AutomaticDecompression := [THttpCompressionMethod.Any];
end;

destructor TXHamsterScraper.Destroy;
begin
  FClient.Free;
  inherited;
end;

function TXHamsterScraper.GetHtml(const AUrl: string): string;
var
  LResp: IHTTPResponse;
begin
  FClient.CustomHeaders['Referer'] := FHost + '/';
  FClient.CustomHeaders['Accept'] := 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
  LResp := FClient.Get(AUrl);
  if (LResp.StatusCode < 200) or (LResp.StatusCode >= 400) then
    raise ENetHTTPClientException.CreateFmt('xhamster: HTTP %d for %s',
      [LResp.StatusCode, AUrl]);
  Result := LResp.ContentAsString(TEncoding.UTF8);
end;

function TXHamsterScraper.MakeListUrl(const AQuery: string; APage: integer;
  AKind: TXHamsterListKind): string;
var
  LQuery, LBase: string;
begin
  if APage < 1 then APage := 1;
  LQuery := AQuery.Trim;

  if (AKind in [XhSearch, XhCategory]) and LQuery.IsEmpty then
    AKind := XhNewest;

  case AKind of
    XhSearch:
    begin
      Result := FHost + '/search/' + TNetEncoding.URL.EncodePath(LQuery);
      if APage > 1 then
        Result := Result + '?page=' + APage.ToString;
      Exit;
    end;
    XhNewest:   LBase := FHost + '/newest';
    XhBest:     LBase := FHost + '/best';
    XhCategory: LBase := FHost + '/categories/' +
      TNetEncoding.URL.EncodePath(LQuery.ToLower.Replace(' ', '-'));
  end;

  if APage > 1 then
    Result := LBase + '/' + APage.ToString
  else
    Result := LBase;
end;

function TXHamsterScraper.Search(const AQuery: string; APage: integer;
  AKind: TXHamsterListKind): TXHamsterVideoAr;
begin
  Result := XhParseList(GetHtml(MakeListUrl(AQuery, APage, AKind)));
end;

procedure TXHamsterScraper.FetchFull(var AVideo: TXHamsterVideo);
begin
  XhParseVideoPage(GetHtml(AVideo.PageUrl), AVideo);
end;

end.
