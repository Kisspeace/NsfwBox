{ Part of NsfwBox - https://github.com/Kisspeace/NsfwBox }
unit NsfwBox.Provider.XHamster;

interface
uses
  System.SysUtils, System.Classes, XSuperObject,
  XHamster.Scraper, NsfwBox.Interfaces, NsfwBox.Consts;

type

  TNBoxXHamsterItem = class(TNBoxItemBase, IUIdAsStr, IHasTags, IHasArtists,
   IHasCaption, IFetchableContent, IFetchableTags)
    protected
      FVideo: TXHamsterVideo;
      function GetTags: TNBoxItemTagAr;
      function GetTagsFetched: boolean;
      function GetContentFetched: boolean;
      function GetArtists: TNBoxItemArtisAr;
      function GetCaption: string;
      function GetContentUrls: TArray<string>; override;
      function GetThumbnailUrl: string; override;
      function GetUidStr: string;
    public
      procedure Assign(ASource: INBoxItem); override;
      function Clone: INBoxItem; override;
      constructor Create; override;
      { Properties ------- }
      property Origin;
      property Video: TXHamsterVideo read FVideo write FVideo;
  end;

  TNBoxSearchReqXHamster = class(TNBoxSearchRequestBase)
    protected
      FKind: TXHamsterListKind;
      function GetOrigin: integer; override;
    public
      function Clone: INBoxSearchRequest; override;
      property Origin;
      property Request;
      property PageId;
      property Kind: TXHamsterListKind read FKind write FKind;
      constructor Create; override;
  end;

  function XHamsterKindToStr(AValue: TXHamsterListKind): string;

implementation

function XHamsterKindToStr(AValue: TXHamsterListKind): string;
begin
  case AValue of
    XhSearch:   Result := 'Search';
    XhNewest:   Result := 'Newest';
    XhBest:     Result := 'Best';
    XhCategory: Result := 'Category';
  else
    Result := '';
  end;
end;

{ TNBoxXHamsterItem }

procedure TNBoxXHamsterItem.Assign(ASource: INBoxItem);
begin
  if not ( ASource is TNBoxXHamsterItem ) then
    Exit;
  Self.Video := ( ASource as TNBoxXHamsterItem ).Video;
end;

function TNBoxXHamsterItem.Clone: INBoxItem;
begin
  Result := TNBoxXHamsterItem.Create;
  Result.Assign(Self);
end;

constructor TNBoxXHamsterItem.Create;
begin
  Inherited;
  FVideo := Default(TXHamsterVideo);
  FOrigin := PVR_XHAMSTER;
end;

function TNBoxXHamsterItem.GetArtists: TNBoxItemArtisAr;
begin
  if FVideo.AuthorName.IsEmpty then
    Result := []
  else
    Result := [TNBoxItemArtistBase.Create(FVideo.AuthorName, '')];
end;

function TNBoxXHamsterItem.GetCaption: string;
begin
  Result := FVideo.Title;
end;

function TNBoxXHamsterItem.GetContentFetched: boolean;
begin
  Result := FVideo.IsFull;
end;

function TNBoxXHamsterItem.GetContentUrls: TArray<string>;
begin
  Result := FVideo.ContentUrls;
end;

function TNBoxXHamsterItem.GetTags: TNBoxItemTagAr;
begin
  Result := TNBoxItemTagBase.Convert(FVideo.Tags);
end;

function TNBoxXHamsterItem.GetTagsFetched: boolean;
begin
  Result := Self.GetContentFetched;
end;

function TNBoxXHamsterItem.GetThumbnailUrl: string;
begin
  Result := FVideo.ThumbnailUrl;
end;

function TNBoxXHamsterItem.GetUidStr: string;
begin
  Result := FVideo.Id;
end;

{ TNBoxSearchReqXHamster }

function TNBoxSearchReqXHamster.Clone: INBoxSearchRequest;
begin
  Result := TNBoxSearchReqXHamster.Create;
  with Result as TNBoxSearchReqXHamster do begin
    PageId := Self.FPageId;
    Request := Self.FRequest;
    Kind := Self.Kind;
  end;
end;

constructor TNBoxSearchReqXHamster.Create;
begin
  inherited;
  FKind := XhSearch;
  FPageId := 1;
end;

function TNBoxSearchReqXHamster.GetOrigin: integer;
begin
  Result := PVR_XHAMSTER;
end;

end.
