defmodule WordleGame.Game do
  @words ~w(
    about above abuse actor acute admit adopt adult after again agent agree
    ahead alarm album alert alike alive alone along among angel anger angle
    angry apart apple apply arise armor aside asset atlas avoid awake award
    aware awful badly based basic basis batch beach beard beast began begin
    being below bench birth black blame bland blank blast blaze bleak blend
    bless blind block blood bloom blown blues blunt board bound boxer brain
    brand brave bread break breed bride brief bring broad broke brook brown
    brush build built bunch burst cabin candy carry catch cause chalk charm
    chart chase cheap check chess chest chief child china chord civic civil
    claim clash clasp class clean clear clerk click cliff climb cling clock
    clone close cloth cloud clown coach coast comet comic coral couch could
    count court cover crack craft crane crash crazy cream creek crisp cross
    crowd crown crush curve cycle daily dance dated dealt death debut decoy
    delay depot depth devil diary digit dirty dodge draft drain drama drape
    dream drift drink drive drone drown drunk dryer dying eager early earth
    eight elder elite empty ended enemy enter equal error essay event every
    exact exert exist extra faint faith false fancy fatal fault feast fence
    fever field fight final first fixed flame flash flesh flick float flood
    floor flour focus force forge found frame franc freak fresh front frost
    fruit fully funny gauge ghost given glass gleam glide globe gloom glove
    grace grade grain grand grant grasp grass grave great green greet grief
    grill grind groan group grove growl guard guess guide guild guilt gusto
    hasty haven heart heavy hedge hence herbs hinge hoist honor hoped hotel
    hound house human humor hurry ideal image imply index indie infer inner
    input inter irony issue ivory judge juice juicy jumbo juror knife kneel
    knock known label large laser latch later laugh layer learn lease least
    leave level lever light limit liner local lodge logic loose lover lower
    loyal lucky magic major maker manor march marsh match mayor media mercy
    merge merit metal might mirth misty mixed model money month moral mount
    mouse mouth movie mural music naive naval nerve night noble north noted
    novel nurse occur ocean onset opera orbit order other oxide ozone paint
    panel panic paper party pasta patch pause peace peach pearl penny perch
    phase phone piano piece pilot pinch pixel pizza place plain plane plant
    plaza plead pluck plume point polar posed pound power press price prime
    print prior prize probe proud prove pulse punch pupil purse quick quiet
    quota quote raise rally ranch range rapid ratio reach realm rebel rider
    ridge right risky rival river robin robot rocky rough round royal ruler
    sadly saint salad sauce scale scare scene scope score scout screw sense
    seven shade shaft shake shall shame shape share shark sharp sheep shelf
    shell shift shore short shout shove shown siege sight since sixth sized
    skill skimp skirt skull slack slate slave sleep sleet slice slide sling
    slope sloth smart smell smile smoke snake solar solid solve sorry south
    space spare spark speak spend spice spill spine spoke spoon sport spray
    squad stage stain stake stale stamp stand stark stars stash state steal
    steel steep steer stern stick stiff sting stock stoic stone stool story
    stout stove strap stray strip stuck study stunt style sugar sweet swift
    swipe sword table taste teach tears tempt tense tenth terms thank theft
    theme thick thing think third those throw thumb tidal tiger title toast
    today token total touch tower toxic trace track trade trail train trait
    trash trawl tread treat trend trial tribe trick tried troop truck truly
    trunk trust truth tuner twice twist ultra under unify union unite until
    upper upset urban usage using usual utter vague valid value vapor vault
    video vigil viral virus visit vital vivid vogue voice voter waste watch
    water weary weave weigh weird widen witch woman women world worry worth
    would wrath wreck write yacht yield young youth zesty
  )

  def word_list, do: @words

  def random_word, do: Enum.random(@words)

  def valid_word?(word), do: String.downcase(word) in @words

  @doc """
  Returns a list of statuses [:green | :yellow | :gray] for each letter.
  Handles duplicate letters correctly.
  """
  def check_guess(guess, answer) do
    guess_chars = String.graphemes(String.downcase(guess))
    answer_chars = String.graphemes(String.downcase(answer))

    # First pass: mark greens and build remaining pool
    {statuses, remaining} =
      Enum.zip(guess_chars, answer_chars)
      |> Enum.reduce({[], answer_chars}, fn {g, a}, {acc, rem} ->
        if g == a do
          {acc ++ [:green], List.delete(rem, a)}
        else
          {acc ++ [nil], rem}
        end
      end)

    # Second pass: mark yellows and grays
    {final, _} =
      Enum.zip(guess_chars, statuses)
      |> Enum.reduce({[], remaining}, fn {g, s}, {acc, rem} ->
        cond do
          s == :green -> {acc ++ [:green], rem}
          g in rem -> {acc ++ [:yellow], List.delete(rem, g)}
          true -> {acc ++ [:gray], rem}
        end
      end)

    final
  end
end
